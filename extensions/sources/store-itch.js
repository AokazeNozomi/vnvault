(api, operation, input) => {
  if (!['catalog','sync'].includes(operation) || !api.secrets()) throw Error('Requires a profile:owned token');
  const page = Number.isInteger(input.page) && input.page > 0 ? input.page : 1;
  const data = JSON.parse(api.http('https://api.itch.io/profile/owned-keys?page=' + page + '&per_page=100'));
  const games = new Map();
  for (const {game} of data.owned_keys) {
    if (game && game.id && game.title) {
      games.set(game.id, {id:String(game.id), title:game.title, url:game.url});
    }
  }
  api.emitBatch([...games.values()]);
  return {more:data.owned_keys.length !== 0};
}
