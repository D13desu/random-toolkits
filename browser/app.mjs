import { formatJSON, encode, compareText, calculateCIDR, hashBytes } from './tools.mjs';
const $ = id => document.getElementById(id);
const definitions = {
  json: { title: 'JSON formatter', category: 'STRUCTURED DATA', description: 'Format or minify JSON and check its syntax.', label: 'JSON input', placeholder: '{"hello":"world","ready":true}', action: 'Format JSON', operations: [['pretty', 'Format · 2-space indentation'], ['compact', 'Minify']] },
  diff: { title: 'Text comparison', category: 'SIDE BY SIDE', description: 'Compare up to 1,000 lines per side. + added, − removed; line endings are normalized.', label: 'Before', placeholder: 'Paste the original text…', action: 'Compare text' },
  encoding: { title: 'Encoding utilities', category: 'TEXT TRANSFORMATIONS', description: 'Encode or decode UTF-8 text with Base64 or URL component encoding.', label: 'Text input', placeholder: 'Paste text to encode or decode…', action: 'Convert text', operations: [['base64-encode', 'Text → Base64'], ['base64-decode', 'Base64 → UTF-8 text'], ['url-encode', 'Text → URL component'], ['url-decode', 'URL component → text']] },
  hash: { title: 'File hashes', category: 'FILE INTEGRITY', description: 'Calculate a file digest locally. A matching hash confirms equality, not who published the file.', action: 'Calculate hash', operations: [['SHA-256', 'SHA-256'], ['SHA-384', 'SHA-384'], ['SHA-512', 'SHA-512']] },
  cidr: { title: 'CIDR calculator', category: 'NETWORK PLANNING', description: 'Calculate an IPv4 subnet. /31 uses point-to-point semantics; /32 describes a single host.', label: 'IPv4 address / prefix', placeholder: '192.168.1.10/24', action: 'Calculate subnet' }
};
let active = 'json', generation = 0;
function status(message, error = false) { $('status').textContent = message; $('status').dataset.error = String(error); }
function clear() {
  generation++;
  for (const id of ['input', 'second', 'output', 'expected', 'file']) $(id).value = '';
  $('copy').disabled = true; $('run').disabled = false; status('');
}
function show(tool) {
  active = tool; clear();
  const def = definitions[tool];
  $('tool-title').textContent = def.title; $('tool-category').textContent = def.category;
  $('tool-description').textContent = def.description;
  $('run').replaceChildren(document.createTextNode(def.action + ' →'));
  $('input-label').textContent = def.label || 'Text input';
  $('input').placeholder = def.placeholder || '';
  $('input').style.minHeight = tool === 'cidr' ? '65px' : '150px';
  $('output').style.minHeight = tool === 'cidr' ? '215px' : '145px';
  $('input').required = tool !== 'hash' && tool !== 'diff';
  $('file').required = tool === 'hash';
  $('text-fields').hidden = tool === 'hash'; $('file-fields').hidden = tool !== 'hash';
  $('second-field').hidden = tool !== 'diff'; $('text-fields').classList.toggle('two-columns', tool === 'diff');
  $('operation-field').hidden = !def.operations;
  $('operation').replaceChildren(...(def.operations || []).map(([value, label]) => new Option(label, value)));
  document.querySelectorAll('[data-tool]').forEach(link => {
    if (link.dataset.tool === tool) link.setAttribute('aria-current', 'page');
    else link.removeAttribute('aria-current');
  });
}
function route() {
  const key = location.hash.slice(1);
  if (definitions[key]) show(key);
}
document.querySelectorAll('[data-tool]').forEach(link => link.addEventListener('click', event => {
  event.preventDefault();
  const tool = link.dataset.tool;
  if (location.hash !== '#' + tool) history.pushState(null, '', '#' + tool);
  if (active !== tool) show(tool);
}));
window.addEventListener('hashchange', route);
window.addEventListener('popstate', route);
show(definitions[location.hash.slice(1)] ? location.hash.slice(1) : 'json');
$('clear').addEventListener('click', () => { clear(); (active === 'hash' ? $('file') : $('input')).focus(); });
$('tool-form').addEventListener('input', () => {
  // Invalidate pending hashes and results whenever their inputs change.
  generation++; $('output').value = ''; $('copy').disabled = true;
  $('run').disabled = false; status('');
});
$('tool-form').addEventListener('submit', async event => {
  event.preventDefault();
  const token = ++generation, tool = active;
  $('output').value = ''; $('copy').disabled = true; status(''); $('run').disabled = true;
  try {
    let result, message = 'Done. Processed locally.', mismatch = false;
    switch (tool) {
      case 'json': result = formatJSON($('input').value, $('operation').value === 'compact'); message = 'Valid JSON. ' + ($('operation').value === 'compact' ? 'Minified.' : 'Formatted.'); break;
      case 'diff': {
        const diff = compareText($('input').value, $('second').value);
        result = diff.text; message = diff.added || diff.removed ? `${diff.added} added · ${diff.removed} removed` : 'The texts are identical.';
        break;
      }
      case 'encoding': result = encode($('input').value, $('operation').value); break;
      case 'cidr': result = Object.entries(calculateCIDR($('input').value)).map(([label, value]) => `${label.padEnd(18)} ${value}`).join('\n'); break;
      case 'hash': {
        const file = $('file').files[0], algorithm = $('operation').value, expected = $('expected').value.trim().toLowerCase();
        if (!file) throw new Error('Choose a file first.');
        if (file.size > 100 * 1024 * 1024) throw new Error('Choose a file up to 100 MiB.');
        if (expected && !new RegExp(`^[a-f0-9]{${Number(algorithm.slice(4)) / 4}}$`).test(expected)) throw new Error(`Expected hash must be a ${algorithm} hexadecimal digest.`);
        if (!globalThis.crypto?.subtle) throw new Error('File hashing requires HTTPS or localhost in a supported browser.');
        status('Calculating locally…');
        result = await hashBytes(await file.arrayBuffer(), algorithm);
        mismatch = Boolean(expected && result !== expected);
        message = expected ? (result === expected ? 'Match — the file matches the expected hash.' : 'Mismatch — the file does not match the expected hash.') : `${algorithm} calculated for ${file.name}.`;
        break;
      }
    }
    if (token !== generation) return;
    $('output').value = result; $('copy').disabled = !result; status(message, mismatch);
  } catch (error) {
    if (token === generation) status(error.message || 'Unable to process this input.', true);
  } finally { if (token === generation) $('run').disabled = false; }
});
$('copy').addEventListener('click', async () => {
  try { await navigator.clipboard.writeText($('output').value); status('Result copied.'); }
  catch { $('output').focus(); $('output').select(); status('Select and copy the result using your keyboard.'); }
});
