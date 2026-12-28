(api, operation, input) => {
  if (!api.secrets()) throw Error('Requires a SteamGridDB API key');
  const base = 'https://www.steamgriddb.com/api/v2/';
  if (operation === 'search' && typeof input.query === 'string' && input.query.trim()) {
    const games = JSON.parse(api.http(base + 'search/autocomplete/' + encodeURIComponent(input.query.trim())));
    api.emitBatch(games.data.map(g => ({id:String(g.id),title:g.name})));
    return {more:false};
  }
  if (operation !== 'details' || !/^\d+$/.test(input.id)) throw Error('Invalid request');
  const mapArt = data => Array.isArray(data)
    ? data.filter(g => g.nsfw === false && g.untagged !== true)
        .map(g => ({url:g.url, thumbnail:g.thumb, sexual:0, violence:null}))
    : [];
  const sized = JSON.parse(api.http(base + 'grids/game/' + input.id + '?dimensions=600x900&nsfw=false&humor=false'));
  let images = mapArt(sized.data);
  if (images.length === 0) {
    const fallback = JSON.parse(api.http(base + 'grids/game/' + input.id + '?nsfw=false&humor=false'));
    images = mapArt(fallback.data);
  }
  let heroes = [];
  try {
    const heroResult = JSON.parse(api.http(base + 'heroes/game/' + input.id + '?nsfw=false&humor=false'));
    heroes = mapArt(heroResult.data);
  } catch (_) {
    heroes = [];
  }
  return {id:input.id,image:images[0] || null,artwork:images,hero:heroes[0] || null,heroes:heroes};
}
