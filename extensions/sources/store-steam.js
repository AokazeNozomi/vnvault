(api, operation, input) => {
  if (!/^\d{17}$/.test(input.steamId) || !api.secrets()) {
    throw Error('Requires Steam ID and Web API key');
  }
  const ADULT_DESCRIPTORS = new Set([1, 3, 4]);
  const APP_ID_PATTERN = /^[1-9]\d{0,9}$/;
  const MAX_PRIVATE_IDS = 100;
  const PRIVATE_PAGE_SIZE = 10;
  const hasAdult = ids => Array.isArray(ids) && ids.some(id => ADULT_DESCRIPTORS.has(id));
  const parsePrivateIds = raw => {
    if (!Array.isArray(raw)) return [];
    const seen = new Set();
    const out = [];
    for (const item of raw) {
      if (typeof item !== 'string' || !APP_ID_PATTERN.test(item) || seen.has(item)) continue;
      seen.add(item);
      out.push(item);
      if (out.length >= MAX_PRIVATE_IDS) break;
    }
    return out;
  };
  const lookupAppDetails = id => {
    try {
      const details = JSON.parse(api.http(
        'https://store.steampowered.com/api/appdetails?appids=' + id
      ));
      const entry = details?.[id];
      if (!entry || entry.success !== true || !entry.data || typeof entry.data !== 'object' || Array.isArray(entry.data)) {
        return { ok: false, title: 'Steam App ' + id, isAdult: true };
      }
      const name = typeof entry.data.name === 'string' && entry.data.name.trim()
        ? entry.data.name.trim()
        : 'Steam App ' + id;
      const descriptors = entry.data.content_descriptors;
      const isAdult = descriptors && typeof descriptors === 'object' && !Array.isArray(descriptors)
        ? hasAdult(descriptors.ids)
        : false;
      return { ok: true, title: name, isAdult };
    } catch (_) {
      return { ok: false, title: 'Steam App ' + id, isAdult: true };
    }
  };
  const privateIds = parsePrivateIds(input.privateAppIds);
  if (operation === 'download') {
    if (typeof input.id !== 'string' || !APP_ID_PATTERN.test(input.id)) {
      throw Error('Invalid Steam app ID');
    }
    const appId = Number(input.id);
    const filter = encodeURIComponent(JSON.stringify({
      steamid: input.steamId,
      include_appinfo: true,
      include_played_free_games: true,
      skip_unvetted_apps: false,
      appids_filter: [appId],
    }));
    const ownedRes = JSON.parse(api.http(
      'https://api.steampowered.com/IPlayerService/GetOwnedGames/v1/?input_json=' + filter
    ));
    const ownedGames = ownedRes?.response?.games;
    const owned = Array.isArray(ownedGames)
      ? ownedGames.find(g => g && g.appid === appId)
      : null;
    if (!owned && !privateIds.includes(input.id)) {
      throw Error('App not owned');
    }
    let isAdult = owned ? hasAdult(owned.content_descriptorids) : false;
    if (input.standardOnly && !isAdult) {
      if (lookupAppDetails(input.id).isAdult) {
        isAdult = true;
      }
    }
    return { type: 'steamDepot', id: input.id, isAdult };
  }
  if (!['catalog', 'sync'].includes(operation)) {
    throw Error('Unsupported operation');
  }
  if (operation === 'sync' && input.cursor && typeof input.cursor === 'object' &&
      Array.isArray(input.cursor.privateIds) &&
      Number.isInteger(input.cursor.offset) && input.cursor.offset >= 0) {
    const remainingIds = parsePrivateIds(input.cursor.privateIds);
    const offset = input.cursor.offset;
    const chunk = remainingIds.slice(offset, offset + PRIVATE_PAGE_SIZE);
    const rows = [];
    for (const id of chunk) {
      const details = lookupAppDetails(id);
      rows.push({
        id,
        title: details.title,
        playtime: 0,
        isAdult: details.isAdult,
      });
    }
    api.emitBatch(rows);
    const nextOffset = offset + PRIVATE_PAGE_SIZE;
    return nextOffset < remainingIds.length
      ? {more: true, cursor: {privateIds: remainingIds, offset: nextOffset}}
      : {more: false};
  }
  const url = 'https://api.steampowered.com/IPlayerService/GetOwnedGames/v1/?include_appinfo=1&include_played_free_games=1&skip_unvetted_apps=0&steamid=' + input.steamId;
  const { response } = JSON.parse(api.http(url));
  if (!response || typeof response !== 'object') throw Error('Library unavailable');
  const hasCount = Number.isSafeInteger(response.game_count) && response.game_count >= 0;
  if (!hasCount && privateIds.length === 0) throw Error('Library unavailable');
  const games = response.games ?? [];
  const expectedCount = hasCount ? response.game_count : 0;
  if (!Array.isArray(games) || games.length !== expectedCount) throw Error('Library unavailable');
  const page = Math.max(1, Math.trunc(Number(input.page) || 1));
  // GetOwnedGames always returns the whole library. Fill the worker batch
  // during refresh rather than fetching that library again every 100 games.
  const size = input.bulk ? 5000 : 100;
  const ownedPages = Math.max(1, Math.ceil(games.length / size));
  if (page <= ownedPages) {
    api.emitBatch(games.slice((page - 1) * size, page * size).map(g => {
      if (!Number.isSafeInteger(g.appid) || g.appid < 1 || !g.name) throw Error('Invalid game');
      return {
        id: String(g.appid),
        title: g.name,
        playtime: g.playtime_forever,
        isAdult: hasAdult(g.content_descriptorids),
      };
    }));
    if (page < ownedPages) {
      return {more: true};
    }
    const ownedSet = new Set(games.map(g => String(g.appid)));
    const missingPrivateIds = privateIds.filter(id => !ownedSet.has(id));
    if (missingPrivateIds.length === 0) {
      return {more: false};
    }
    return {
      more: true,
      cursor: {privateIds: missingPrivateIds, offset: 0},
    };
  }
  const ownedSet = new Set(games.map(g => String(g.appid)));
  const chunkIndex = page - ownedPages - 1;
  const chunk = privateIds.slice(chunkIndex * PRIVATE_PAGE_SIZE, (chunkIndex + 1) * PRIVATE_PAGE_SIZE);
  const rows = [];
  for (const id of chunk) {
    if (ownedSet.has(id)) continue;
    const details = lookupAppDetails(id);
    rows.push({
      id,
      title: details.title,
      playtime: 0,
      isAdult: details.isAdult,
    });
  }
  api.emitBatch(rows);
  return { more: (chunkIndex + 1) * PRIVATE_PAGE_SIZE < privateIds.length };
}
