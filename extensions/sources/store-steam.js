(api, operation, input) => {
  if (!/^\d{17}$/.test(input.steamId) || !api.secrets()) {
    throw Error('Requires Steam ID and Web API key');
  }
  if (operation === 'download') {
    if (typeof input.id !== 'string' || !/^[1-9]\d{0,9}$/.test(input.id)) {
      throw Error('Invalid Steam app ID');
    }
    return {type: 'steamDepot', id: input.id};
  }
  if (!['catalog','sync'].includes(operation)) {
    throw Error('Unsupported operation');
  }
  const url = 'https://api.steampowered.com/IPlayerService/GetOwnedGames/v1/?include_appinfo=1&steamid=' + input.steamId;
  const {response} = JSON.parse(api.http(url));
  const games = response.games ?? [];
  if (!Array.isArray(games) || games.length !== response.game_count) throw Error('Library unavailable');
  const page = Math.max(1, Math.trunc(Number(input.page) || 1));
  // GetOwnedGames always returns the whole library. Fill the worker batch
  // during refresh rather than fetching that library again every 100 games.
  const size = input.bulk ? 5000 : 100;
  api.emitBatch(games.slice((page - 1) * size, page * size).map(g => {
    if (!Number.isSafeInteger(g.appid) || g.appid < 1 || !g.name) throw Error('Invalid game');
    return {id:String(g.appid), title:g.name, playtime:g.playtime_forever};
  }));
  return {more:games.length > page * size};
}
