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
  const base = 'https://app.jastusa.com/api/v2/shop/account/user-games-translations';
  function loadPage(p) {
    const data = JSON.parse(api.http(base + '?page=' + p + '&itemsPerPage=50'));
    const rows = Array.isArray(data)
      ? data
      : Array.isArray(data?.['hydra:member'])
        ? data['hydra:member']
        : Array.isArray(data?.items)
          ? data.items
          : null;
    if (!rows) throw Error('Invalid catalog');
    const items = rows.map(row => {
      const rawId = row?.gameId ?? row?.game?.id ?? row?.id;
      const id = rawId == null ? '' : String(rawId).trim();
      const title = String(row?.title ?? row?.game?.name ?? row?.name ?? '').trim();
      if (!id || !title) throw Error('Invalid product');
      const flags = [row?.isAdult, row?.adult, row?.nsfw].filter(
        v => v !== undefined && v !== null
      );
      const isAdult = flags.length === 0 || flags.some(v => v !== false);
      return {
        id,
        title,
        catalogPage: p,
        isAdult,
      };
    });
    const total = Number.isInteger(data?.['hydra:totalItems'])
      ? data['hydra:totalItems']
      : Number.isInteger(data?.total)
        ? data.total
        : null;
    return {
      items,
      more: total != null ? total > p * 50 : rows.length >= 50,
    };
  }
  if (operation === 'download') {
    if (owned.length > 0) {
      if (!selected) throw Error('No approved file');
      return {id: selected.id};
    }
    if (typeof input.id !== 'string' || !input.id.trim() || input.id.length > 128) {
      throw Error('Expected an owned game ID');
    }
    if (input.standardOnly) {
      const {items} = loadPage(page);
      const match = items.find(item => item.id === input.id);
      if (!match || match.isAdult !== false) throw Error('Content denied');
    }
    const data = JSON.parse(api.http(base + '/generate-link', {
      gameId: input.id,
      downloaded: false,
    }));
    const url = typeof data?.url === 'string' ? data.url : '';
    if (!url.startsWith('https://')) {
      throw Error('Download link unavailable');
    }
    return {id: input.id, type: 'https', url, sha256: null};
  }
  if (!['sync', 'catalog'].includes(operation)) throw Error('Unsupported operation');
  const {items, more} = loadPage(page);
  api.emitBatch(items);
  return {
    store: 'JAST USA',
    more,
  };
}
