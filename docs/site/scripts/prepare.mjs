import { copyFile, cp, mkdir, readFile, writeFile } from 'node:fs/promises';
import SwaggerParser from '@apidevtools/swagger-parser';
import Ajv from 'ajv/dist/2020.js';
import addFormats from 'ajv-formats';

const read = path => readFile(path, 'utf8');
const json = async path => JSON.parse(await read(path));
const schema = '../extensions/index.schema.json';
const validator = new Ajv({ allErrors: true, strictTypes: false });
addFormats(validator);
const validate = validator.compile(await json(schema));
if (!validate(await json('../../extensions/index.json'))) {
  throw new Error(JSON.stringify(validate.errors));
}
await copyFile(schema, 'public/index.schema.json');
// Use Scalar's prebuilt ESM bundle and its version-matched chunks locally.
const scalar = 'node_modules/@scalar/api-reference';
await cp(scalar + '/dist/browser', 'public/scalar', { recursive: true });
for (const notice of ['LICENSE', 'THIRD_PARTY_NOTICES']) {
  await copyFile(scalar + '/' + notice, 'public/scalar/' + notice);
}
const api = await SwaggerParser.validate('public/openapi.yaml', { resolve: { external: false } });
const routes = await read('../../apps/vnvault_server/lib/src/auth/routes.dart');
const implemented = new Set([...routes.matchAll(/'(\/auth\/[a-z/-]+)'/g)].map(m => m[1]));
for (const route of new Set([...implemented, ...Object.keys(api.paths).filter(k => k.startsWith('/auth/'))])) {
  if (!implemented.has(route) || !api.paths[route]) throw new Error('Authentication route mismatch ' + route);
}

const output = 'src/content/docs/generated';
await mkdir(output, { recursive: true });
const guide = (name, title, body) => writeFile(
  output + '/' + name + '.md',
  '---\ntitle: ' + JSON.stringify(title) + '\n---\n\n' + body.trim() + '\n',
);
for (const [slug, file] of Object.entries({
  saves: '../saves.md', privacy: '../privacy.md', linux: '../linux.md', extensions: '../extensions/README.md',
})) {
  const source = await read(file);
  const heading = source.match(/^# ([^\r\n]+)/);
  if (!heading) throw new Error('Expected a title in ' + file);
  const body = source.slice(heading[0].length)
    .replaceAll('](index.schema.json)', '](/index.schema.json)')
    .replaceAll('](../../extensions/', '](https://github.com/AokazeNozomi/vnvault/blob/main/extensions/');
  await guide(slug, heading[1], body);
}

// Consume the generated Dart client so the published signatures use the same
// method names and named arguments as real clients. Reject changes to the
// generator's shape instead of silently dropping undecodable methods.
const client = await read('../../packages/vnvault_client/lib/src/protocol/client.dart');
const scopes = {
  admin: 'admin', extension: 'admin', build: 'library.download', library: 'library.read',
  play: 'sessions.control', hostAgent: 'host.agent', save: 'saves.write',
};
const lines = [
  'Generated from the Serverpod Dart client. Use these methods on an authenticated Client. Each section lists the required scope.',
  'See the [Dart API](/dart/) for models, [saves](/generated/saves/) for conflict handling and [HTTP](/http/) for file transfer.',
];
let count = 0;
const remaining = new Set(Object.keys(scopes));
for (const [, body] of client.matchAll(/class Endpoint\w+ extends \w+\.EndpointRef \{([\s\S]*?)\n\}/g)) {
  const name = body.match(/get name => '([^']+)'/)[1];
  if (!remaining.delete(name)) throw new Error('Missing or repeated scope for ' + name);
  lines.push('## ' + name, 'Required scope `' + scopes[name] + '`');
  for (const [, result, method, params] of body.matchAll(/\w+\.Future<([^\n]+?)> (\w+)\(([^)]*)\)\s*=>/g)) {
    const args = params.trim().replace(/,$/, '');
    const signature = 'Future<' + result + '> client.' + name + '.' + method + '(' + args + ')';
    lines.push('`' + signature.replace(/\b_i\w+\./g, '').replace(/\s+/g, ' ') + '`');
    count++;
  }
}
if (remaining.size || !count || count !== [...client.matchAll(/\.callServerEndpoint</g)].length) {
  throw new Error('Unexpected generated RPC client format');
}
await guide('rpc', 'Serverpod RPC', lines.join('\n\n'));
