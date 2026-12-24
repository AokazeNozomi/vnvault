(api, operation, input) => {
  const id = String(input.id || '').trim().toUpperCase();
  if (operation !== 'details' || !/^(RJ|VJ)[0-9]{6,10}$/.test(id)) throw Error('Expected product ID');
  const base = 'https://www.dlsite.com/';
  const products = JSON.parse(api.http(base + 'home/api/=/product.json?workno=' + id));
  if (!Array.isArray(products)) throw Error('Malformed catalog');
  // Older IDs are sometimes absent. Padding them can select a different work.
  const product = products.find(row => row?.workno === id);
  if (!product) return {id, available:false, reason:'unavailable'};
  if (typeof product.work_name !== 'string' || !product.work_name.trim()) throw Error('Malformed product');
  const site = ['home','soft','pro','maniax'].includes(product.site_id) ? product.site_id : 'home';
  return {
    id, available:true, title: product.work_name, original: product.work_name,
    aliases: product.work_name_kana ? [product.work_name_kana] : [],
    isAdult: product.age_category_string !== 'general',
    released: product.regist_date?.split(' ')[0],
    developers: product.maker_name ? [{id:product.maker_id, name:product.maker_name}] : [],
    links: [{label:'DLsite', url:base + site + '/work/=/product_id/' + id + '.html'}],
  };
}
