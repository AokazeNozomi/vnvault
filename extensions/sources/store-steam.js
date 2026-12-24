(api, operation, input) => {
  if (!['catalog','sync'].includes(operation) || !/^\d{17}$/.test(input.steamId) || !api.secrets()) {
    throw Error('Requires Steam ID and Web API key');
  }
  const url = 'https://api.steampowered.com/IPlayerService/GetOwnedGames/v1/?include_appinfo=1&steamid=' + input.steamId;
  const {response} = JSON.parse(api.http(url));
  if (!Array.isArray(response.games) && response.game_count !== 0) throw Error('Library unavailable');
  const page = Math.max(1, Math.trunc(Number(input.page) || 1));
  api.emitBatch((response.games || []).slice((page - 1) * 100, page * 100).map(g => ({
    id:String(g.appid), title:g.name, playtime:g.playtime_forever,
  })));
  return {more:response.game_count > page * 100};
}
