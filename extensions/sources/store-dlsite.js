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
    return {store: 'DLsite', more: owned.length > page * 100};
  }
  const assertSession = body => {
    const sample = String(body || '').slice(0, 262144);
    if (!sample.trim() ||
        /(?:id=["']challenge-form["']|cf_chl_opt|\/cdn-cgi\/challenge-platform\/|<title>\s*just a moment\b|\bcf-browser-verification\b|class=["'][^"']*\bcf-challenge\b|id=["']cf-challenge["']|<form[^>]+action=["'][^"']*\/login(?:\/|["'?])|<input[^>]+(?:name=["']login_id["']|type=["']password["']))/i.test(sample)) {
      throw Error('DLsite session expired or challenged; re-import your session cookie or use purchase export JSON');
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
  const isRowAdult = row => {
    const hasStr = row?.age_category_string !== undefined && row?.age_category_string !== null;
    const hasNum = row?.age_category !== undefined && row?.age_category !== null;
    return (
      (!hasStr && !hasNum) ||
      (hasStr && row.age_category_string !== 'general') ||
      (hasNum && row.age_category !== 1)
    );
  };
  if (operation === 'download') {
    if (owned.length > 0) {
      if (!selected) throw Error('No approved file');
      return {id: selected.id};
    }
    const id = typeof input.id === 'string' ? input.id.trim().toUpperCase() : '';
    if (!/^[RBV]J\d{6,8}$/.test(id)) throw Error('Invalid DLsite product ID');
    if (input.standardOnly) {
      const metaRaw = api.http('https://www.dlsite.com/home/api/=/product.json?workno=' + id);
      const metaTrimmed = String(metaRaw || '').trimLeft();
      if (metaTrimmed.startsWith('<')) assertSession(metaTrimmed);
      let metaRows;
      try {
        metaRows = JSON.parse(metaRaw);
      } catch {
        throw Error('Content denied');
      }
      const match = Array.isArray(metaRows)
        ? metaRows.find(row => String(row?.workno ?? '').trim().toUpperCase() === id)
        : null;
      if (!match || isRowAdult(match)) throw Error('Content denied');
    }
    const html = api.http('https://www.dlsite.com/home/download/=/product_id/' + id + '.html');
    assertSession(html);
    const links = contentLinks(html);
    const escapedId = id.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    const stores = input.standardOnly
      ? '(?:home|books|soft|eng)'
      : '(?:home|maniax|pro|books|soft|eng|ecchi-eng)';
    const dlPattern = new RegExp(
      '^(?:https://www\\.dlsite\\.com)?/' +
        stores +
        '/download/(?:split/)?=/product_id/' +
        escapedId +
        '(?:\\.html|\\.part\\d+\\.exe|/[^/?#]+)?$'
    );
    const target = links.find(link =>
      typeof link.href === 'string' && dlPattern.test(link.href)
    );
    if (!target) throw Error('DLsite download link unavailable; session may be expired');
    const resolveUrl = target.href.startsWith('/')
      ? 'https://www.dlsite.com' + target.href
      : target.href;
    return {id, type: 'resolve', resolveUrl};
  }
  if (!['sync', 'catalog'].includes(operation)) throw Error('Unsupported operation');
  const raw = api.http('https://www.dlsite.com/home/api/=/purchases.json?page=' + page);
  const trimmed = String(raw || '').trimLeft();
  if (trimmed.startsWith('<')) assertSession(trimmed);
  let data;
  try {
    data = JSON.parse(raw);
  } catch {
    throw Error('DLsite session expired or challenged; re-import your session cookie or use purchase export JSON');
  }
  const rows = Array.isArray(data) ? data : Array.isArray(data?.works) ? data.works : null;
  if (!rows) throw Error('Invalid catalog');
  const items = rows.map(row => {
    const id = String(row?.workno ?? row?.product_id ?? '').trim().toUpperCase();
    const title = String(row?.work_name ?? row?.title ?? id).trim();
    if (!/^[RBV]J\d{6,8}$/.test(id) || !title) throw Error('Invalid product');
    return {id, title, isAdult: isRowAdult(row)};
  });
  api.emitBatch(items);
  return {store: 'DLsite', more: Boolean(data?.has_more ?? (rows.length >= 100))};
}
