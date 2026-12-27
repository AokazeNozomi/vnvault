(api, operation, input) => {
  if (!api.secrets()) throw Error('Connect the store first');
  const page = Number.isInteger(input.page) && input.page > 0 ? input.page : 1;
  const owned = Array.isArray(input.owned) ? input.owned : [];
  const selected = owned.find(row => row.id === input.id);
  if (input.exportOnly) {
    if (operation === 'download') {
      if (!selected) throw Error('Unknown purchase');
      return {id: selected.id};
    }
    if (!['sync', 'catalog'].includes(operation)) throw Error('Unsupported operation');
    api.emitBatch(owned.slice((page - 1) * 100, page * 100));
    return {store: 'JAST USA', more: owned.length > page * 100};
  }
  const base = 'https://app.jaststore.com/api/v2/shop/account';
  const safeRatings = new Set(['E', 'E10+', 'T', 'EVERYONE', 'TEEN']);
  function translationIdFor(row) {
    const direct = row?.translationId ?? row?.game?.translations?.en_US?.id;
    if (direct != null && /^\d+$/.test(String(direct))) return String(direct);
    const translations = row?.game?.translations;
    if (translations && typeof translations === 'object') {
      const first = Object.values(translations).find(v => v && v.id != null);
      if (first && /^\d+$/.test(String(first.id))) return String(first.id);
    }
    return null;
  }
  function loadPage(p) {
    const data = JSON.parse(api.http(base + '/user-games?page=' + p + '&itemsPerPage=50'));
    const rows = Array.isArray(data)
      ? data
      : Array.isArray(data?.products)
        ? data.products
        : Array.isArray(data?.['hydra:member'])
          ? data['hydra:member']
          : Array.isArray(data?.items)
            ? data.items
            : null;
    if (!rows) throw Error('Invalid catalog');
    const items = rows.map(row => {
      const rawId = row?.gameId ?? row?.game?.id ?? row?.productId ?? row?.id;
      const id = rawId == null ? '' : String(rawId).trim();
      const title = String(row?.title ?? row?.name ?? row?.productName ?? row?.game?.name ?? '').trim();
      if (!id || !title) throw Error('Invalid product');
      const flags = [row?.isAdult, row?.adult, row?.nsfw].filter(
        v => v !== undefined && v !== null
      );
      const rating = String(row?.esrbRating ?? row?.eSRBRating ?? '').trim().toUpperCase();
      const isAdult = flags.length > 0
        ? flags.some(v => v !== false)
        : !safeRatings.has(rating);
      const translationId = translationIdFor(row);
      const item = {id, title, catalogPage: p, isAdult};
      if (translationId != null) item.translationId = translationId;
      return item;
    });
    const total = Number.isInteger(data?.['hydra:totalItems'])
      ? data['hydra:totalItems']
      : Number.isInteger(data?.total)
        ? data.total
        : null;
    const more = Number.isInteger(data?.pages)
      ? p < data.pages
      : total != null
        ? total > p * 50
        : rows.length >= 50;
    return {items, more};
  }
  function pickGameLink(links) {
    if (!Array.isArray(links) || links.length === 0) return null;
    const valid = links.filter(l => l && l.gameLinkId != null);
    if (valid.length === 0) return null;
    const current = valid.filter(l => l.isOutdated !== true);
    const pool = current.length > 0 ? current : valid;
    const windows = pool.find(l =>
      Array.isArray(l.platforms) &&
      l.platforms.some(pl => String(pl).toLowerCase().includes('win'))
    );
    return windows ?? pool[0];
  }
  if (operation === 'download') {
    if (owned.length > 0) {
      if (!selected) throw Error('No approved file');
      return {id: selected.id};
    }
    if (typeof input.id !== 'string' || !input.id.trim() || input.id.length > 128) {
      throw Error('Expected an owned game ID');
    }
    const {items} = loadPage(page);
    const match = items.find(item => item.id === input.id);
    if (!match) {
      throw Error('Review the catalog again');
    }
    if (input.standardOnly && match.isAdult !== false) {
      throw Error('Content denied');
    }
    let body = {
      gameId: /^\d+$/.test(input.id) ? Number(input.id) : input.id,
      downloaded: false,
    };
    if (match?.translationId != null && /^\d+$/.test(String(match.translationId))) {
      const tx = JSON.parse(api.http(base + '/game-translations/' + match.translationId));
      const link = pickGameLink(tx?.gamePathLinks);
      if (link) {
        body = {
          gameId: link.gameId ?? body.gameId,
          gameLinkId: link.gameLinkId,
          downloaded: false,
        };
      }
    }
    const data = JSON.parse(api.http(base + '/user-games/generate-link', body));
    const url = typeof data?.url === 'string'
      ? data.url
      : typeof data?.downloadUrl === 'string'
        ? data.downloadUrl
        : '';
    if (!url.startsWith('https://')) {
      throw Error('Download link unavailable');
    }
    return {id: input.id, type: 'https', url, sha256: null};
  }
  if (!['sync', 'catalog'].includes(operation)) throw Error('Unsupported operation');
  const {items, more} = loadPage(page);
  api.emitBatch(items);
  return {store: 'JAST USA', more};
}
