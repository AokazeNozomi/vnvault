(api, operation, input) => {
  if (!['catalog','sync'].includes(operation) || !api.secrets()) throw Error('Requires an account token');
  const page = Number.isInteger(input.page) && input.page > 0 ? input.page : 1;
  const url = 'https://www.gog.com/account/getFilteredProducts?mediaType=1&sortBy=title&page=' + page;
  const data = JSON.parse(api.http(url));
  api.emitBatch(data.products.map(product => ({
    id:String(product.id), title:product.title,
  })));
  return {more:data.totalPages > page};
}
