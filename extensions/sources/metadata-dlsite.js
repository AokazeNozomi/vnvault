(api, operation, input) => {
  const id = String(input.id || '').toUpperCase();
  if (operation !== 'details' || !/^(RJ|VJ)[0-9]{6,10}$/.test(id)) throw Error('Expected product ID');
  const base = 'https://www.dlsite.com/home/';
  const products = JSON.parse(api.http(base + 'api/=/product.json?workno=' + id));
  const product = products.find(row => row.workno === id);
  if (!product || !product.work_name) throw Error('Unavailable');
  return {
    id, title: product.work_name, original: product.work_name,
    aliases: product.work_name_kana ? [product.work_name_kana] : [],
    isAdult: product.age_category_string !== 'general',
    released: product.regist_date?.split(' ')[0],
    developers: product.maker_name ? [{id:product.maker_id, name:product.maker_name}] : [],
    links: [{label:'DLsite', url:base + 'work/=/product_id/' + id + '.html'}],
  };
}
