(api, operation, input) => {
  if (input.standardOnly || !api.secrets() || !Array.isArray(input.records)) {
    throw Error('Import an authorized metadata export');
  }
  const fields = new Set(['id', 'gamename', 'furigana', 'brandname', 'median', 'count2', 'sellday']);
  function text(value) {
    if (typeof value !== 'string' || !value.trim() || value.length > 1024 ||
        /[\u0000-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]/.test(value)) {
      throw Error('Invalid text');
    }
    return value.trim();
  }
  function idOf(value) {
    if (!['number', 'string'].includes(typeof value) || !/^[1-9]\d{0,9}$/.test(value)) {
      throw Error('Invalid game ID');
    }
    return String(value);
  }
  function number(value, max) {
    if (value == null) return null;
    if (!Number.isInteger(value) || value < 0 || value > max) throw Error('Invalid score or count');
    return value;
  }
  function date(value) {
    if (value == null || value === '2050-01-01') return null;
    if (typeof value !== 'string' || !/^\d{4}-\d\d-\d\d$/.test(value) ||
        new Date(value).toISOString().slice(0, 10) !== value) throw Error('Invalid release date');
    return value;
  }
  const entries = new Map();
  for (const row of input.records) {
    if (Object.keys(row).some(k => !fields.has(k))) throw Error('Unexpected field');
    const id = idOf(row.id);
    if (entries.has(id)) throw Error('Duplicate game');
    const title = text(row.gamename);
    const brand = row.brandname;
    const developers = brand == null ? [] : typeof brand === 'number'
      ? [{id:idOf(brand)}] : [{name:text(brand)}];
    entries.set(id, {
      id, title, original:title,
      aliases:row.furigana == null || row.furigana === '' ? [] : [text(row.furigana)],
      developers, rating:number(row.median, 100), votes:number(row.count2, 2147483647),
      released:date(row.sellday), isAdult:true,
    });
  }
  if (operation === 'validate') return {valid:true};
  if (operation === 'details') {
    const id = idOf(input.id);
    const record = entries.get(id);
    return record ? {...record, available:true} : {id, available:false, reason:'unavailable'};
  }
  if (operation !== 'search') throw Error('Unsupported operation');
  const query = text(input.query).toLowerCase();
  const page = Number.isInteger(input.page) && input.page > 0 ? input.page : 1;
  const games = [...entries.values()].filter(row => row.id === query ||
    [row.title, ...row.aliases].some(value => value.toLowerCase().includes(query)));
  api.emitBatch(games.slice((page - 1) * 25, page * 25));
  return {more:games.length > page * 25};
}
