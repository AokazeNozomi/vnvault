(api, operation, input) => {
  if (!['catalog','sync','download'].includes(operation) || !api.secrets()) throw Error('Connect the store first');
  const page = Number.isInteger(input.page) && input.page > 0 ? input.page : 1;
  const selected = input.owned.find(p => p.id === input.id);
  if (operation === 'download' && !selected) throw Error('No approved file');
  if (input.exportOnly) {
    if (operation === 'download') return {id: selected.id};
    api.emitBatch(input.owned.slice((page - 1) * 100, page * 100));
    return {more: input.owned.length > page * 100};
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
