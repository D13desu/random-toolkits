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

await build({ entryPoints: ['src/md5-library.mjs'], bundle: true, minify: true, format: 'esm', target: ['es2022'], outfile: 'vendor/md5.mjs', legalComments: 'eof' });
const hashes = JSON.parse(await readFile('node_modules/@noble/hashes/package.json', 'utf8'));
const hashesLicense = await readFile('node_modules/@noble/hashes/LICENSE', 'utf8');
await writeFile('vendor/LICENSE-noble-hashes.txt', `@noble/hashes ${hashes.version}\nhttps://github.com/paulmillr/noble-hashes\n\n${hashesLicense}`);
console.log(`Built self-hosted MD5 (@noble/hashes ${hashes.version}).`);
