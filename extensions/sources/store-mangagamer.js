(api, operation, input) => {
  if (!api.secrets()) throw Error('Provide a purchase export');
  if (operation === 'download') {
    const product = input.owned.find(row => row.id === input.id);
    if (!product) throw Error('Unknown purchase');
    return {id: product.id};
  }
  if (!['sync', 'catalog'].includes(operation)) throw Error('Unsupported operation');
  const page = Number.isInteger(input.page) && input.page > 0 ? input.page : 1;
  api.emitBatch(input.owned.slice((page - 1) * 100, page * 100));
  return {store: 'MangaGamer', more: input.owned.length > page * 100};
}
