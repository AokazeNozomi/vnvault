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
  function normalizeCoverUrl(raw) {
    if (typeof raw !== 'string') return null;
    let value = raw.trim();
    if (!value || value.length > 2048 || /[\x00-\x20\x7f\\]/.test(value)) return null;
    if (value.startsWith('//')) value = 'https:' + value;
    if (!value.startsWith('https://')) return null;
    const pathEnd = value.split(/[?#]/, 1)[0];
    if (!/\.(?:jpg|jpeg|png|webp)$/i.test(pathEnd)) {
      value = pathEnd + '_glx_vertical_cover.jpg';
    }
    return value.length <= 2048 ? value : null;
  }
  function loadPage(p) {
    const url = 'https://www.gog.com/account/getFilteredProducts?mediaType=1&sortBy=title&page=' + p;
    const data = JSON.parse(api.http(url));
    if (!Number.isInteger(data.totalPages) || data.totalPages < 0 ||
        (data.page != null && data.page !== p)) throw Error('Invalid catalog');
    const games = data.products.map(product => {
      if (!Number.isSafeInteger(product.id) || product.id < 1 || !product.title) {
        throw Error('Invalid product');
      }
      const flags = [product.isAdult, product.adult].filter(
        v => v !== undefined && v !== null
      );
      const isAdult = flags.length === 0 ? null : flags.some(v => v !== false);
      const coverUrl = normalizeCoverUrl(product.image);
      const item = {
        id:String(product.id),
        title:product.title,
        catalogPage:p,
        isAdult,
      };
      if (coverUrl != null) item.coverUrl = coverUrl;
      return item;
    });
    return {games, more:data.totalPages > p};
  }
  if (operation === 'download' && owned.length === 0) {
    if (!/^[1-9]\d{0,15}$/.test(input.id)) throw Error('Expected an owned game ID');
    if (input.standardOnly) {
      const {games} = loadPage(page);
      const match = games.find(g => g.id === input.id);
      if (!match || match.isAdult !== false) throw Error('Content denied');
    }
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
  const {games, more} = loadPage(page);
  if (operation === 'download') {
    // A changed sort order requires a fresh sync and review.
    const match = games.find(g => g.id === selected.id);
    if (!match) throw Error('Review the catalog again');
    if (input.standardOnly && match.isAdult === true) throw Error('Content denied');
    return {id:selected.id};
  }
  api.emitBatch(games);
  return {more};
}
