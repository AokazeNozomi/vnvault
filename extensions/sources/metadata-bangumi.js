(api, operation, input) => {
  function item(game) {
    return {
      id:String(game.id), title:game.name, original:game.name,
      aliases:game.name_cn ? [game.name_cn] : [], description:game.summary,
      rating:game.rating?.score ? game.rating.score * 10 : null,
      released:game.date, isAdult:game.nsfw !== false,
      links:[{label:'Bangumi',url:'https://bgm.tv/subject/' + game.id}],
    };
  }
  if (operation === 'search' && typeof input.query === 'string' && input.query.trim()) {
    const page = Math.max(1, Math.trunc(Number(input.page) || 1));
    const result = JSON.parse(api.http('https://api.bgm.tv/v0/search/subjects?limit=25&offset=' + 25 * (page - 1),
      {keyword:input.query.trim(), filter:{type:[4], ...(input.standardOnly ? {nsfw:false} : {})}}));
    api.emitBatch(result.data.map(item));
    return {more:result.total > page * 25};
  }
  if (operation !== 'details' || !/^\d+$/.test(input.id)) throw Error('Invalid request');
  const game = JSON.parse(api.http('https://api.bgm.tv/v0/subjects/' + input.id));
  if (game.type !== 4) throw Error('Not a game');
  return item(game);
}
