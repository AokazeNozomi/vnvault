import { stat, readFile, readdir } from 'node:fs/promises';
import { parseHTML } from 'linkedom';

const site = 'https://docs.invalid';
const pages = new Map();
const parse = async path => {
  if (!pages.has(path)) pages.set(path, parseHTML(await readFile(path, 'utf8')).document);
  return pages.get(path);
};
const errors = [];
for (const required of ['scalar/standalone.esm.js', 'dart/index.html', 'openapi.yaml']) {
  if (!(await stat('dist/' + required)).isFile()) errors.push(required);
}
for (const entry of await readdir('dist', { recursive: true })) {
  const path = entry.replaceAll('\\', '/');
  // Dartdoc validates its own API tree. Verify links into its public root.
  if (!path.endsWith('.html') || path.startsWith('dart/')) continue;
  const doc = await parse('dist/' + path);
  for (const link of doc.querySelectorAll('a[href],script[src],link[rel=stylesheet],img[src]')) {
    const href = link.getAttribute('href') ?? link.getAttribute('src');
    const url = new URL(href, site + '/' + path);
    if (url.origin !== site) continue;
    try {
      let file = 'dist' + decodeURIComponent(url.pathname);
      if ((await stat(file)).isDirectory()) file += '/index.html';
      if (!(await stat(file)).isFile()) throw new Error('Missing target');
      if (url.hash && file.endsWith('.html') && !(await parse(file)).getElementById(decodeURIComponent(url.hash.slice(1)))) {
        throw new Error('Missing anchor');
      }
    } catch {
      errors.push(path + ' → ' + href);
    }
  }
}
if (errors.length) throw new Error([...new Set(errors)].join('\n'));
console.log('Checked internal links in ' + pages.size + ' pages.');
