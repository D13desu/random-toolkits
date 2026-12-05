import { build } from 'esbuild';
import { readFile, writeFile, mkdir } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
process.chdir(path.dirname(fileURLToPath(import.meta.url)));
await mkdir('dist', { recursive: true });
const results = [];
for (const [source, output] of [['app', 'editor'], ['large-app', 'large-editor']]) {
  results.push(await build({ entryPoints: [`src/${source}.mjs`], bundle: true, minify: true, format: 'esm', target: ['es2022'], outfile: `dist/${output}.js`, metafile: true, legalComments: 'eof' }));
}
const inputs = [...new Set(results.flatMap(result => Object.keys(result.metafile.inputs)))];
const packages = new Map();
for (const input of inputs.filter(input => input.startsWith('node_modules/'))) {
  let directory = path.dirname(input);
  while (directory !== '.' && directory !== 'node_modules') {
    try {
      const metadata = JSON.parse(await readFile(path.join(directory, 'package.json'), 'utf8'));
      if (!packages.has(metadata.name)) {
        let license = '';
        for (const name of ['LICENSE', 'LICENSE.txt', 'LICENSE.md', 'license']) {
          try { license = await readFile(path.join(directory, name), 'utf8'); break; } catch {}
        }
        if (!license) throw new Error(`Missing license for ${metadata.name}`);
        packages.set(metadata.name, `${metadata.name} ${metadata.version} (${metadata.license})\n${license.trim()}`);
      }
      break;
    } catch (error) {
      if (error.code !== 'ENOENT') throw error;
      directory = path.dirname(directory);
    }
  }
}
await writeFile('dist/LICENSES.txt', 'Bundled editor dependencies\n\n' + [...packages.entries()].sort(([a], [b]) => a.localeCompare(b, 'en')).map(([, value]) => value).join('\n\n---\n\n') + '\n');
console.log(`Built local editor (${inputs.length} modules).`);
