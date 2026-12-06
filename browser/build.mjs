import { build } from 'esbuild';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
process.chdir(path.dirname(fileURLToPath(import.meta.url)));
await mkdir('vendor', { recursive: true });
await build({ entryPoints: ['src/diff-library.mjs'], bundle: true, minify: true, format: 'esm', target: ['es2022'], outfile: 'vendor/diff.mjs', legalComments: 'eof' });
const metadata = JSON.parse(await readFile('node_modules/diff/package.json', 'utf8'));
const license = await readFile('node_modules/diff/LICENSE', 'utf8');
await writeFile('vendor/LICENSE-diff.txt', `jsdiff ${metadata.version}\nhttps://github.com/kpdecker/jsdiff\n\n${license}`);
console.log(`Built self-hosted jsdiff ${metadata.version}.`);
await build({ entryPoints: ['src/yaml-library.mjs'], bundle: true, minify: true, format: 'esm', target: ['es2022'], outfile: 'vendor/yaml.mjs', legalComments: 'eof' });
const yaml = JSON.parse(await readFile('node_modules/yaml/package.json', 'utf8'));
const yamlLicense = await readFile('node_modules/yaml/LICENSE', 'utf8');
await writeFile('vendor/LICENSE-yaml.txt', `yaml ${yaml.version}\nhttps://github.com/eemeli/yaml\n\n${yamlLicense}`);
console.log(`Built self-hosted YAML ${yaml.version}.`);

await build({ entryPoints: ['src/md5-library.mjs'], bundle: true, minify: true, format: 'esm', target: ['es2022'], outfile: 'vendor/md5.mjs', legalComments: 'eof' });
const hashes = JSON.parse(await readFile('node_modules/@noble/hashes/package.json', 'utf8'));
const hashesLicense = await readFile('node_modules/@noble/hashes/LICENSE', 'utf8');
await writeFile('vendor/LICENSE-noble-hashes.txt', `@noble/hashes ${hashes.version}\nhttps://github.com/paulmillr/noble-hashes\n\n${hashesLicense}`);
console.log(`Built self-hosted MD5 (@noble/hashes ${hashes.version}).`);

// Only the inspector worker imports these assets, on explicit inspection.
await mkdir('../inspect/vendor', { recursive: true });
await build({ entryPoints: ['src/libmagic-library.mjs'], bundle: true, minify: true, format: 'esm', platform: 'browser', target: ['es2022'], external: ['fs', 'crypto'], define: { 'globalThis.process': 'undefined' }, outfile: '../inspect/vendor/libmagic.mjs', legalComments: 'eof' });
const magic = JSON.parse(await readFile('node_modules/wasmagic/package.json', 'utf8'));
if (magic.version !== '1.0.12') throw Error('Review libmagic version/database provenance before updating WASMagic.');
await writeFile('../inspect/vendor/libmagic-wrapper.wasm', await readFile('node_modules/wasmagic/dist/libmagic-wrapper.wasm'));
const magicLicense = await readFile('node_modules/wasmagic/LICENSE', 'utf8');
const engineLicense = await readFile('node_modules/wasmagic/dist/libmagic.LICENSE', 'utf8');
await writeFile('../inspect/vendor/LICENSE-libmagic.txt', `WASMagic ${magic.version}\nhttps://github.com/moshen/wasmagic/tree/0603216834f8026e341333f3c86c9eb5e06a9295\n\n${magicLicense}\n\nlibmagic / file 5.48 and bundled default magic database\nhttps://github.com/file/file/tree/eb754ace19fed5481d8142426543100a2d6bae4e\n\n${engineLicense}`);
console.log(`Built self-hosted libmagic 5.48 (WASMagic ${magic.version}) and full embedded database.`);
