(api, operation, input) => {
  if (!['catalog','sync','download'].includes(operation) || !api.secrets()) throw Error('Connect the store first');
  const page = Number.isInteger(input.page) && input.page > 0 ? input.page : 1;
  const owned = Array.isArray(input.owned) ? input.owned : [];
  const selected = owned.find(p => p.id === input.id);
  if (operation === 'download' && owned.length > 0 && !selected) throw Error('No approved file');
  if (input.exportOnly) {
    if (operation === 'download') return {id: selected.id};
    api.emitBatch(owned.slice((page - 1) * 100, page * 100));
    return {more: owned.length > 100 * page};
  }
  if (operation === 'download' && owned.length === 0) {
    if (!/^[1-9]\d{0,15}$/.test(input.id)) throw Error('Expected an owned game ID');
    const details = JSON.parse(api.http('https://www.gog.com/account/gameDetails/' + input.id + '.json'));
    const downloads = Array.isArray(details?.downloads) ? details.downloads : [];
    let manualPath = null;
    for (const entry of downloads) {
      const platforms = Array.isArray(entry) ? entry[1] : entry;
      const win = Array.isArray(platforms?.windows) ? platforms.windows : [];
      for (const file of win) {
        const candidate = typeof file?.manualUrl === 'string' ? file.manualUrl : '';
        if (/^\/downloads\/[a-zA-Z0-9/_.-]+$/.test(candidate) && !candidate.includes('..')) {
          manualPath = candidate;
          break;
        }
      }
      if (manualPath) break;
    }
    if (!manualPath) throw Error('No Windows installer link available');
    return {id: input.id, type: 'resolve', resolveUrl: 'https://www.gog.com' + manualPath};
  }
  const url = 'https://www.gog.com/account/getFilteredProducts?mediaType=1&sortBy=title&page=' + page;
  const data = JSON.parse(api.http(url));
  if (!Number.isInteger(data.totalPages) || data.totalPages < 0 ||
      (data.page != null && data.page !== page)) throw Error('Invalid catalog');
  const games = data.products.map(product => {
    if (!Number.isSafeInteger(product.id) || product.id < 1 || !product.title) {
      throw Error('Invalid product');
    }
    return {id:String(product.id), title:product.title, catalogPage:page};
  });
  if (operation === 'download') {
    // A changed sort order requires a fresh sync and review.
    if (!games.some(g => g.id === selected.id)) throw Error('Review the catalog again');
    return {id:selected.id};
  }
  api.emitBatch(games);
  return {more:data.totalPages > page};
}
