(api, operation, input) => {
  if (!api.secrets()) throw Error('Requires a SteamGridDB API key');
  const base = 'https://www.steamgriddb.com/api/v2/';
  if (operation === 'search' && typeof input.query === 'string' && input.query.trim()) {
    const games = JSON.parse(api.http(base + 'search/autocomplete/' + encodeURIComponent(input.query.trim())));
    api.emitBatch(games.data.map(g => ({id:String(g.id),title:g.name})));
    return {more:false};
  }
  if (operation !== 'details' || !/^\d+$/.test(input.id)) throw Error('Invalid request');
  const art = JSON.parse(api.http(base + 'grids/game/' + input.id + '?nsfw=false&humor=false'));
  const images = art.data.filter(g => g.nsfw === false && g.untagged !== true)
    .map(g => ({url:g.url, thumbnail:g.thumb, sexual:0, violence:null}));
  return {id:input.id,image:images[0] || null,artwork:images};
}
