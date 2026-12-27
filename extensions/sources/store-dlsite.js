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
    return {store: 'DLsite', more: owned.length > page * 100};
  }
  throw Error('DLsite live operations are handled by the server DLsite worker');
}
