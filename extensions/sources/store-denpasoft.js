(api, operation, input) => {
  if (!api.secrets()) throw Error('Provide a session cookie or purchase export');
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
    return {store: 'Denpasoft', more: owned.length > page * 100};
  }
  const assertSession = body => {
    const sample = String(body || '').slice(0, 262144);
    if (!sample.trim() ||
        /(?:id=["']challenge-form["']|cf_chl_opt|\/cdn-cgi\/challenge-platform\/|<title>\s*just a moment\b|\bcf-browser-verification\b|class=["'][^"']*\bcf-challenge\b|id=["']cf-challenge["']|class=["'][^"']*\bwoocommerce-form-login\b|<input[^>]+(?:type=["']password["']|name=["']password["']))/i.test(sample)) {
      throw Error('Denpasoft session expired or challenged; re-import your session cookie or use purchase export JSON');
    }
  };
  const stripTagBlocks = (raw, tags) => {
    let out = String(raw || '');
    for (const tag of tags) {
      const openPrefix = '<' + tag;
      const closeToken = '</' + tag + '>';
      let result = '';
      let cursor = 0;
      const lower = out.toLowerCase();
      while (cursor < out.length) {
        const start = lower.indexOf(openPrefix, cursor);
        if (start < 0) {
          result += out.slice(cursor);
          break;
        }
        const boundary = lower.charCodeAt(start + openPrefix.length);
        const isBoundary = boundary === 62 || boundary === 47 || boundary <= 32;
        if (!isBoundary) {
          result += out.slice(cursor, start + openPrefix.length);
          cursor = start + openPrefix.length;
          continue;
        }
        const closeStart = lower.indexOf(closeToken, start + openPrefix.length);
        if (closeStart < 0) {
          result += out.slice(cursor);
          break;
        }
        result += out.slice(cursor, start);
        cursor = closeStart + closeToken.length;
      }
      out = result;
    }
    return out;
  };
  const contentLinks = html =>
    api.html(stripTagBlocks(html, ['script', 'style', 'svg', 'noscript', 'nav', 'footer']), 'a');
  if (operation === 'download') {
    if (owned.length > 0) {
      if (!selected) throw Error('No approved file');
      return {id: selected.id};
    }
    const id = typeof input.id === 'string' ? input.id.trim() : '';
    if (!id || id.length > 128 || /[^a-zA-Z0-9._-]/.test(id)) {
      throw Error('Invalid Denpasoft product ID');
    }
    const html = api.http('https://denpasoft.com/my-account/downloads/');
    assertSession(html);
    const allowedQuery = new Set(['download_file', 'order', 'email', 'key', 'uid', 'download_item', '_wpnonce']);
    const links = contentLinks(html);
    const match = links.find(link => {
      if (typeof link.href !== 'string') return false;
      let rest;
      if (link.href.startsWith('https://denpasoft.com/')) {
        rest = link.href.slice('https://denpasoft.com'.length);
      } else if (link.href.startsWith('/')) {
        rest = link.href;
      } else {
        return false;
      }
      const qIdx = rest.indexOf('?');
      if (qIdx < 0 || rest.includes('#')) return false;
      const pathPart = rest.slice(0, qIdx);
      if (pathPart !== '/' && pathPart !== '/my-account/downloads/') return false;
      const pairs = rest.slice(qIdx + 1).split('&').filter(Boolean);
      const seenId = [];
      for (const pair of pairs) {
        const eq = pair.indexOf('=');
        const key = eq >= 0 ? pair.slice(0, eq) : pair;
        const val = eq >= 0 ? pair.slice(eq + 1) : '';
        if (!allowedQuery.has(key)) return false;
        if (key === 'download_file') seenId.push(val);
      }
      return seenId.length === 1 && seenId[0] === id;
    });
    if (!match) throw Error('Denpasoft download link unavailable; session may be expired');
    const resolveUrl = match.href.startsWith('/')
      ? 'https://denpasoft.com' + match.href
      : match.href;
    return {id, type: 'resolve', resolveUrl};
  }
  if (!['sync', 'catalog'].includes(operation)) throw Error('Unsupported operation');
  const html = api.http('https://denpasoft.com/my-account/downloads/');
  assertSession(html);
  const links = contentLinks(html);
  const items = [];
  const seen = new Set();
  for (const link of links) {
    const href = typeof link.href === 'string' ? link.href : '';
    const title = String(link.text || '').trim();
    const match = href.match(/download_file=([a-zA-Z0-9._-]{1,128})/);
    if (!match || !title || seen.has(match[1])) continue;
    seen.add(match[1]);
    items.push({id: match[1], title, isAdult: true});
  }
  api.emitBatch(items.slice((page - 1) * 100, page * 100));
  return {store: 'Denpasoft', more: items.length > page * 100};
}
