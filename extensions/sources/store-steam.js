(api, operation, input) => {
  if (!/^\d{17}$/.test(input.steamId) || !api.secrets()) {
    throw Error('Requires Steam ID and Web API key');
  }
  const ADULT_DESCRIPTORS = new Set([1, 3, 4]);
  const hasAdult = ids => Array.isArray(ids) && ids.some(id => ADULT_DESCRIPTORS.has(id));
  if (operation === 'download') {
    if (typeof input.id !== 'string' || !/^[1-9]\d{0,9}$/.test(input.id)) {
      throw Error('Invalid Steam app ID');
    }
    const appId = Number(input.id);
    const filter = encodeURIComponent(JSON.stringify({
      steamid: input.steamId,
      include_appinfo: true,
      appids_filter: [appId],
    }));
    const ownedRes = JSON.parse(api.http(
      'https://api.steampowered.com/IPlayerService/GetOwnedGames/v1/?input_json=' + filter
    ));
    const ownedGames = ownedRes?.response?.games;
    const owned = Array.isArray(ownedGames)
      ? ownedGames.find(g => g && g.appid === appId)
      : null;
    if (!owned) throw Error('App not owned');
    let isAdult = hasAdult(owned.content_descriptorids);
    if (input.standardOnly && !isAdult) {
      const details = JSON.parse(api.http(
        'https://store.steampowered.com/api/appdetails?appids=' + input.id
      ));
      const entry = details?.[input.id];
      if (!entry || entry.success !== true || !entry.data || typeof entry.data !== 'object' || Array.isArray(entry.data)) {
        isAdult = true;
      } else {
        const descriptors = entry.data.content_descriptors;
        if (descriptors && typeof descriptors === 'object' && !Array.isArray(descriptors) && hasAdult(descriptors.ids)) {
          isAdult = true;
        }
      }
    }
    return {type: 'steamDepot', id: input.id, isAdult};
  }
  if (!['catalog','sync'].includes(operation)) {
    throw Error('Unsupported operation');
  }
  const url = 'https://api.steampowered.com/IPlayerService/GetOwnedGames/v1/?include_appinfo=1&steamid=' + input.steamId;
  const {response} = JSON.parse(api.http(url));
  const games = response.games ?? [];
  if (!Array.isArray(games) || games.length !== response.game_count) throw Error('Library unavailable');
  const page = Math.max(1, Math.trunc(Number(input.page) || 1));
  // GetOwnedGames always returns the whole library. Fill the worker batch
  // during refresh rather than fetching that library again every 100 games.
  const size = input.bulk ? 5000 : 100;
  api.emitBatch(games.slice((page - 1) * size, page * size).map(g => {
    if (!Number.isSafeInteger(g.appid) || g.appid < 1 || !g.name) throw Error('Invalid game');
    return {
      id: String(g.appid),
      title: g.name,
      playtime: g.playtime_forever,
      isAdult: hasAdult(g.content_descriptorids),
    };
  }));
  return {more:games.length > page * size};
}
