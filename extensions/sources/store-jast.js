(api, operation, input) => {
  if (!api.secrets()) throw Error('Connect the store first');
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
    return {store: 'JAST USA', more: owned.length > page * 100};
  }
  const base = 'https://app.jaststore.com/api/v2/shop/account';
  const safeRatings = new Set(['E', 'E10+', 'T', 'EVERYONE', 'TEEN']);
  function translationIdFor(row) {
    const direct = row?.translationId ?? row?.game?.translations?.en_US?.id;
    if (direct != null && /^\d+$/.test(String(direct))) return String(direct);
    const translations = row?.game?.translations;
    if (translations && typeof translations === 'object') {
      const first = Object.values(translations).find(v => v && v.id != null);
      if (first && /^\d+$/.test(String(first.id))) return String(first.id);
    }
    return null;
  }
  function normalizeCoverUrl(raw, cdnBase) {
    if (typeof raw !== 'string') return null;
    let value = raw.trim();
    if (!value || value.length > 2048 || /[\x00-\x20\x7f\\]/.test(value)) return null;
    if (value.startsWith('//')) {
      value = 'https:' + value;
    } else if (!value.startsWith('https://')) {
      if (value.includes('://') || value.startsWith('data:') || value.startsWith('javascript:')) {
        return null;
      }
      const base = (typeof cdnBase === 'string' && cdnBase.trim().startsWith('https://'))
        ? cdnBase.trim().replace(/\/+$/, '') + '/'
        : 'https://app.jaststore.com/media/image/';
      const path = value.replace(/^\/+/, '');
      if (!path) return null;
      value = base + path;
    }
    if (value.length > 2048 || /[\x00-\x20\x7f\\]/.test(value)) return null;
    if (!value.startsWith('https://')) return null;
    return value;
  }
  function extractCoverUrl(row, variant) {
    const cdnBase = variant?.imageCdnUrl ?? row?.imageCdnUrl ?? null;
    const productImages = variant?.productImages ?? row?.productImages;
    const preferredKeys = [
      'PRODUCT_LIBRARY_CAPSULE',
      'PRODUCT_VERTICAL_CAPSULE',
      'PRODUCT_MAIN_CAPSULE',
      'main',
      'cover',
      'tall',
      'tallCatalog',
    ];
    const pickFromImage = img => {
      if (!img) return null;
      if (typeof img === 'string') return normalizeCoverUrl(img, cdnBase);
      if (typeof img !== 'object') return null;
      const thumbs = img.thumbnails && typeof img.thumbnails === 'object' ? img.thumbnails : null;
      for (const candidate of [
        thumbs?.tall,
        thumbs?.tallCatalog,
        thumbs?.main,
        img.url,
        img.thumbnailUrl,
        img.path,
      ]) {
        const normalized = normalizeCoverUrl(candidate, cdnBase);
        if (normalized) return normalized;
      }
      return null;
    };
    if (productImages && typeof productImages === 'object' && !Array.isArray(productImages)) {
      for (const key of preferredKeys) {
        if (Object.prototype.hasOwnProperty.call(productImages, key)) {
          const url = pickFromImage(productImages[key]);
          if (url) return url;
        }
      }
      for (const [key, value] of Object.entries(productImages)) {
        if (/background/i.test(key)) continue;
        const url = pickFromImage(value);
        if (url) return url;
      }
    } else if (Array.isArray(productImages)) {
      for (const key of preferredKeys) {
        const match = productImages.find(img => img && (img.type === key || img.imageType === key));
        const url = pickFromImage(match);
        if (url) return url;
      }
      const fallback = productImages.find(img => img && !/background/i.test(String(img.type ?? img.imageType ?? '')));
      const url = pickFromImage(fallback);
      if (url) return url;
    }
    const rawImages = Array.isArray(row?.images) ? row.images : [];
    for (const key of preferredKeys) {
      const match = rawImages.find(img => img && (img.type === key || img.imageType === key));
      const url = pickFromImage(match);
      if (url) return url;
    }
    for (const direct of [row?.coverUrl, row?.cover, row?.image, variant?.coverUrl, variant?.image]) {
      const url = pickFromImage(direct);
      if (url) return url;
    }
    return null;
  }
  function loadPage(p) {
    const data = JSON.parse(api.http(base + '/user-games?page=' + p + '&itemsPerPage=50'));
    const rows = Array.isArray(data)
      ? data
      : Array.isArray(data?.products)
        ? data.products
        : Array.isArray(data?.['hydra:member'])
          ? data['hydra:member']
          : Array.isArray(data?.items)
            ? data.items
            : null;
    if (!rows) throw Error('Invalid catalog');
    const items = rows.map(row => {
      const variant = row?.variant && typeof row.variant === 'object' ? row.variant : null;
      const rawId = variant?.gameId ?? row?.gameId ?? row?.game?.id ?? variant?.productId ?? row?.productId ?? row?.id;
      const id = rawId == null ? '' : String(rawId).trim();
      const title = String(variant?.productName ?? row?.title ?? row?.name ?? row?.productName ?? row?.game?.name ?? '').trim();
      if (!id || !title) throw Error('Invalid product');
      const flags = [
        row?.isAdult,
        row?.adult,
        row?.nsfw,
        variant?.isAdult,
        variant?.adult,
        variant?.nsfw,
      ].filter(v => v !== undefined && v !== null);
      const ratings = [
        row?.esrbRating,
        row?.eSRBRating,
        variant?.esrbRating,
        variant?.eSRBRating,
      ]
        .map(v => (v == null ? '' : String(v).trim().toUpperCase()))
        .filter(v => v.length > 0);
      const hasAdultFlag = flags.some(v => v !== false);
      const hasUnsafeRating = ratings.some(r => !safeRatings.has(r));
      const isAdult =
        hasAdultFlag || hasUnsafeRating || (flags.length === 0 && ratings.length === 0);
      const translationId = translationIdFor(row);
      const coverUrl = extractCoverUrl(row, variant);
      const item = {id, title, catalogPage: p, isAdult};
      if (translationId != null) item.translationId = translationId;
      if (coverUrl != null) item.coverUrl = coverUrl;
      return item;
    });
    const total = Number.isInteger(data?.['hydra:totalItems'])
      ? data['hydra:totalItems']
      : Number.isInteger(data?.total)
        ? data.total
        : null;
    const more = Number.isInteger(data?.pages)
      ? p < data.pages
      : total != null
        ? total > p * 50
        : rows.length >= 50;
    return {items, more};
  }
  function pickGameLink(links) {
    if (!Array.isArray(links) || links.length === 0) return null;
    const valid = links.filter(l => l && l.gameLinkId != null);
    if (valid.length === 0) return null;
    const current = valid.filter(l => l.isOutdated !== true);
    const pool = current.length > 0 ? current : valid;
    const windows = pool.find(l =>
      Array.isArray(l.platforms) &&
      l.platforms.some(pl => String(pl).toLowerCase().includes('win'))
    );
    return windows ?? pool[0];
  }
  if (operation === 'download') {
    if (owned.length > 0) {
      if (!selected) throw Error('No approved file');
      return {id: selected.id};
    }
    if (typeof input.id !== 'string' || !input.id.trim() || input.id.length > 128) {
      throw Error('Expected an owned game ID');
    }
    const {items} = loadPage(page);
    const match = items.find(item => item.id === input.id);
    if (!match) {
      throw Error('Review the catalog again');
    }
    if (input.standardOnly && match.isAdult !== false) {
      throw Error('Content denied');
    }
    let body = {
      gameId: /^\d+$/.test(input.id) ? Number(input.id) : input.id,
      downloaded: false,
    };
    if (match?.translationId != null && /^\d+$/.test(String(match.translationId))) {
      const tx = JSON.parse(api.http(base + '/game-translations/' + match.translationId));
      const link = pickGameLink(tx?.gamePathLinks);
      if (link) {
        body = {
          gameId: link.gameId ?? body.gameId,
          gameLinkId: link.gameLinkId,
          downloaded: false,
        };
      }
    }
    const data = JSON.parse(api.http(base + '/user-games/generate-link', body));
    const url = typeof data?.url === 'string'
      ? data.url
      : typeof data?.downloadUrl === 'string'
        ? data.downloadUrl
        : '';
    if (!url.startsWith('https://')) {
      throw Error('Download link unavailable');
    }
    return {id: input.id, type: 'https', url, sha256: null};
  }
  if (!['sync', 'catalog'].includes(operation)) throw Error('Unsupported operation');
  const {items, more} = loadPage(page);
  api.emitBatch(items);
  return {store: 'JAST USA', more};
}
