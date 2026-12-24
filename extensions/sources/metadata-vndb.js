(api, operation, input) => {
  const endpoint = 'https://api.vndb.org/kana/';
  function query(path, filters, fields, page = 1, results = 50) {
    return JSON.parse(api.http(endpoint + path, {filters, fields, page, results}));
  }
  function collect(path, filters, fields) {
    const rows = [];
    for (let page = 1; page <= 7; page++) {
      const result = query(path, filters, fields, page);
      rows.push(...result.results);
      if (!result.more) return rows;
    }
    throw Error('Too many results');
  }
  const page = Number.isInteger(input.page) && input.page > 0 ? input.page : 1;
  if (operation === 'tags' || operation === 'traits') {
    // The "latest" symlinks are HTTP redirects. Select a dated file from
    // the public index so the host can keep its no-redirect policy.
    const base = 'https://dl.vndb.org/dump/';
    const dated = api.html(api.http(base), 'a').map(link => link.href)
      .filter(name => /^vndb-(tags|traits)-\d{4}-\d{2}-\d{2}\.json\.gz$/.test(name) &&
        name.startsWith('vndb-' + operation + '-')).sort().pop();
    if (!dated) throw Error('Dictionary unavailable');
    const rows = JSON.parse(api.http(base + dated));
    const prefix = operation === 'tags' ? 'g' : 'i';
    for (let i = 0; i < rows.length; i += 250) {
      api.emitBatch(rows.slice(i, i + 250)
        .filter(r => !input.standardOnly || (r.cat !== 'ero' && !r.sexual))
        .map(r => ({id:prefix + r.id, name:r.name, category:r.cat,
          description:r.description, aliases:r.aliases, parents:r.parents.map(p => prefix + p),
          isAdult:r.cat === 'ero' || !!r.sexual})));
    }
    return {more:false};
  }
  if (operation === 'search' && typeof input.query === 'string' && input.query.trim()) {
    const result = query('vn', ['search', '=', input.query.trim()], 'id,title,alttitle,released', page, 20);
    api.emitBatch(result.results.map(({id,title,alttitle,released}) => ({id,title,original:alttitle,released})));
    return {more:result.more};
  }
  if (operation !== 'details' || !/^v[1-9]\d*$/.test(input.id)) throw Error('Invalid request');
  const media = 'url,sexual,violence,votecount';
  const fields = [
    'id,title,alttitle,titles{title,latin,lang,official,main},aliases,description,length,length_minutes',
    'rating,votecount,released,developers{id,name},extlinks{url,label,name}',
    'image{' + media + ',thumbnail},screenshots{' + media + ',thumbnail}',
    'tags{id,name,category,rating,spoiler,lie},relations{id,title,relation},va{staff{id,name},character.id}',
  ].join(',');
  const vn = query('vn', ['id','=',input.id], fields, 1, 1).results[0];
  if (!vn || vn.id !== input.id) throw Error('Unknown title');
  const linked = ['vn','=', ['id','=',vn.id]];
  const roles = collect('character', linked, [
    'id,name,original,description,traits{id,name,spoiler,lie},vns{id,role,spoiler}',
    'image{' + media + '}',
  ].join(','));
  const releases = collect('release', linked,
    'id,title,released,patch,minage,has_ero,languages.lang,platforms,producers{id,name,publisher,developer}');
  const clean = image => !image || !input.standardOnly ||
    (image.votecount > 0 && image.sexual === 0 && image.violence === 0) ? image : null;
  const characters = roles.flatMap(c => {
    const role = c.vns.find(entry => entry.id === vn.id);
    if (!role || (input.standardOnly && role.spoiler > 0)) return [];
    return [{id:c.id, name:c.name, original:c.original, description:c.description,
      image:clean(c.image), role:role.role, spoiler:role.spoiler,
      traits:c.traits.filter(t => !t.lie && (!input.standardOnly || !t.spoiler)),
      voices:vn.va.filter(voice => voice.character?.id === c.id).map(voice => voice.staff)}];
  });
  const japanese = vn.titles.find(t => t.lang === 'ja' && t.official);
  const original = japanese?.title || vn.alttitle;
  const romaji = japanese?.latin || null;
  const aliases = new Set(vn.aliases || []);
  if (romaji && romaji !== vn.title && romaji !== original) aliases.add(romaji);
  // Derive search facets from the same visible editions as the release list.
  const editions = releases.filter(r => !input.standardOnly ||
    (r.has_ero === false && (r.minage == null || r.minage < 18)));
  const publishers = new Map();
  const languages = new Set();
  for (const release of editions) {
    for (const producer of release.producers || []) {
      if (producer.publisher) publishers.set(producer.id, {id:producer.id,name:producer.name});
    }
    for (const language of release.languages || []) {
      if (language.lang) languages.add(language.lang);
    }
  }
  return {
    id:vn.id, title:vn.title, original, romaji,
    titles:vn.titles, aliases:[...aliases], description:vn.description,
    length:vn.length_minutes, lengthCategory:vn.length, released:vn.released,
    rating:vn.rating, votes:vn.votecount, developers:vn.developers, links:vn.extlinks,
    image:clean(vn.image), screenshots:vn.screenshots.map(clean).filter(Boolean),
    tags:vn.tags.filter(t => !t.lie && (!input.standardOnly || (t.category !== 'ero' && t.spoiler === 0))),
    characters, relations:vn.relations,
    releases:editions, publishers:[...publishers.values()], languages:[...languages],
  };
}
