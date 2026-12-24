(api, operation, input) => {
  if (!api.secrets()) throw Error('Connect the store first');
  const page = Number.isInteger(input.page) && input.page > 0 ? input.page : 1;
  const catalog = ['catalog', 'sync'].includes(operation);
  const selected = input.owned.find(p => p.id === input.id);
  if (operation === 'download' && !selected) throw Error('No approved file');
  if (input.exportOnly) {
    if (operation === 'download') return {id: selected.id};
    if (!catalog) throw Error('An account token is required');
    api.emitBatch(input.owned.slice((page - 1) * 100, page * 100));
    return {more: input.owned.length > page * 100};
  }
  const base = 'https://api.itch.io/';
  const get = path => JSON.parse(api.http(base + path));
  const valid = id => Number.isSafeInteger(id) && id > 0;
  function keys(page, id) {
    const data = get('profile/owned-keys?page=' + page + '&per_page=100' +
      (id ? '&game_ids=' + id : ''));
    if (!Array.isArray(data.owned_keys) || (data.page != null && data.page !== page)) {
      throw Error('Invalid owned keys');
    }
    return data.owned_keys;
  }
  if (!catalog) {
    if (!['uploads', 'download'].includes(operation) || !/^[1-9]\d{0,15}$/.test(input.id)) {
      throw Error('Expected an owned game ID');
    }
    // Recheck ownership when the file is requested. Do not rely on a key
    // from the cached catalog, or accept a key supplied by the caller.
    const files = new Map();
    for (const key of keys(1, input.id)) {
      if (!valid(key.id) || String(key.game_id) !== input.id ||
          String(key.game?.id) !== input.id || (input.standardOnly && key.game.sensitive)) continue;
      if (operation === 'download' && !selected.uploadId) return {id: input.id};
      const {uploads} = get('games/' + input.id + '/uploads?download_key_id=' + key.id);
      for (const upload of uploads) {
        if (!valid(upload.id) || upload.preorder || upload.demo ||
            (upload.game_id != null && String(upload.game_id) !== input.id)) continue;
        const id = String(upload.id);
        if (operation === 'download' && selected.uploadId === id) {
          return {id: input.id, uploadId: id, downloadKeyId: String(key.id)};
        }
        files.set(id, {id, title: upload.filename || upload.display_name || id, size: upload.size});
      }
    }
    if (operation === 'download') throw Error('Upload not owned');
    api.emitBatch([...files.values()]);
    return {more: false};
  }
  const rows = keys(page);
  const games = new Map();
  for (const {game, game_id} of rows) {
    if (!game || !valid(game.id) || game_id !== game.id || !game.title) {
      throw Error('Invalid owned game');
    }
    games.set(game.id, {id:String(game.id), title:game.title, url:game.url,
      isAdult: game.sensitive === true});
  }
  api.emitBatch([...games.values()]);
  return {more:rows.length !== 0};
}
