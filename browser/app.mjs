import { calculateCIDR, planSubnet, formatSubnet } from './subnet.mjs';
import { TextDiffModel } from './text-diff-model.mjs';
import { YAMLRunner } from './yaml-client.mjs';
import { formatJSON, encode, hashBytes, convertTimestamp, cleanupText, HASH_HEX_LENGTHS } from './tools.mjs';
import { DiffRunner } from './diff-client.mjs';
import { FileDiffRunner } from './file-diff-client.mjs';
import { FileDiffView } from './file-diff-view.mjs';
const diffRunner = new DiffRunner();
const yamlRunner = new YAMLRunner();
const $ = id => document.getElementById(id);
const fileRunner = new FileDiffRunner();
let textDiff = null;
const fileView = new FileDiffView({ range: (start, count) => textDiff ? Promise.resolve(textDiff.range(start, count)) : fileRunner.range(start, count) }, { error: error => { status(error.message, true); $('file-export').disabled = true; } });
const definitions = {
  cidr: { title: 'Subnet calculator', category: 'NETWORK PLANNING', description: 'Inspect an IPv4 subnet, or find the smallest subnet that fits your devices, gateways and extra capacity.', action: 'Calculate subnet' },
  yaml: { title: 'YAML Formatter', category: 'STRUCTURED DATA', description: 'Validate and format YAML with 2-space indentation. Preserves comments, anchors and large integers. Up to 1 MiB; processed locally in a background worker.', label: 'YAML input', placeholder: 'name: example\nservices: [web, database]', action: 'Format YAML' },
  json: { title: 'JSON formatter', category: 'STRUCTURED DATA', description: 'Format or minify JSON and check its syntax.', label: 'JSON input', placeholder: '{"hello":"world","ready":true}', action: 'Format JSON', operations: [['pretty', 'Format · 2-space indentation'], ['compact', 'Minify']] },
  diff: { title: 'Diff Checker', category: 'SIDE BY SIDE', description: 'Compare pasted text up to 2 MiB per side, or UTF-8 files up to 50 MiB each. Processing stays in a background worker; CRLF/LF are treated equally.', label: 'Before', placeholder: 'Paste the original text…', action: 'Compare text' },
  encoding: { title: 'Encoding utilities', category: 'TEXT TRANSFORMATIONS', description: 'Encode or decode UTF-8 text with Base64 or URL component encoding.', label: 'Text input', placeholder: 'Paste text to encode or decode…', action: 'Convert text', operations: [['base64-encode', 'Text → Base64'], ['base64-decode', 'Base64 → UTF-8 text'], ['url-encode', 'Text → URL component'], ['url-decode', 'URL component → text']] },
  hash: { title: 'File hashes', category: 'FILE INTEGRITY', description: 'Calculate a file digest locally. SHA-1 and MD5 support legacy checksums. Use SHA-256 or stronger for integrity checks; a hash does not verify the publisher.', action: 'Calculate hash', operations: [['SHA-256', 'SHA-256'], ['SHA-384', 'SHA-384'], ['SHA-512', 'SHA-512'], ['SHA-1', 'SHA-1'], ['MD5', 'MD5']] },
  timestamp: { title: 'Timestamp converter', category: 'LOG & TIME ANALYSIS', description: 'Choose the input format explicitly. Local time uses this device’s time zone; ISO dates require Z or a UTC offset.', label: 'Timestamp or date/time', placeholder: '1735689600', action: 'Convert timestamp', operations: [['unix-s', 'Unix seconds (up to 3 decimal places)'], ['unix-ms', 'Unix milliseconds'], ['iso', 'ISO 8601 · explicit offset / Z'], ['utc', 'Calendar date/time · UTC'], ['local', 'Calendar date/time · local zone']] },
  cleanup: { title: 'Text cleanup', category: 'TEXT TRANSFORMATIONS', description: 'Sort, deduplicate, clean whitespace, or change case. Up to 1 MiB. Cleanup outputs LF line endings; reveal shows the original characters.', label: 'Text input', placeholder: 'Paste a list, log excerpt, or text to clean…', action: 'Clean up text', operations: [['trim-lines', 'Trim each line'], ['trim-trailing', 'Remove trailing spaces / tabs'], ['remove-blank', 'Remove blank / whitespace-only lines'], ['unique', 'Remove duplicate lines · exact'], ['unique-insensitive', 'Remove duplicate lines · ignore case'], ['sort-asc', 'Sort lines A–Z · natural, ignore case'], ['sort-desc', 'Sort lines Z–A · natural, ignore case'], ['collapse', 'Collapse spaces / tabs · changes indentation'], ['upper', 'UPPERCASE'], ['lower', 'lowercase'], ['lf', 'Normalize line endings to LF'], ['reveal', 'Reveal whitespace / hidden characters']] },
};
let active = 'diff', generation = 0;
function status(message, error = false) { $('status').textContent = message; $('status').dataset.error = String(error); }
function invalidateWork() {
  generation++; textDiff = null; yamlRunner.cancel(); diffRunner.cancel(); fileRunner.cancel(); fileView.reset();
  $('cancel-diff').hidden = true; $('diff-progress').hidden = true; $('file-export').disabled = true; $('subnet-result').hidden = true;
}
function updateSubnetMode() {
  const subnet = active === 'cidr', reverse = $('subnet-mode').value === 'hosts';
  $('subnet-fields').hidden = !subnet; $('subnet-mode').disabled = !subnet;
  $('subnet-host-fields').hidden = !reverse; $('subnet-cidr-field').hidden = reverse;
  for (const id of ['subnet-devices', 'subnet-gateways', 'subnet-extra', 'subnet-ip']) $(id).disabled = !subnet || !reverse;
  $('subnet-cidr').disabled = !subnet || reverse;
}
function fileMode() { return active === 'diff' && $('diff-source').value === 'files'; }
function updateDiffMode() {
  const files = fileMode();
  $('diff-source-field').hidden = active !== 'diff'; $('diff-file-fields').hidden = !files;
  $('diff-before-file').required = files; $('diff-after-file').required = files;
  $('text-fields').hidden = active === 'hash' || active === 'cidr' || files; $('output').hidden = active === 'diff';
  document.querySelector('.output-heading').hidden = files;
}
function clear() {
  invalidateWork();
  for (const id of ['input', 'second', 'output', 'expected', 'file', 'diff-before-file', 'diff-after-file', 'subnet-devices', 'subnet-gateways', 'subnet-extra', 'subnet-ip', 'subnet-cidr']) $(id).value = '';
  $('copy').disabled = true; $('apply-result').disabled = true; $('run').disabled = false; status('');
}
function show(tool) {
  active = tool; clear();
  $('diff-source').value = 'text'; updateDiffMode();
  const def = definitions[tool];
  $('tool-title').textContent = def.title; $('tool-category').textContent = def.category;
  $('tool-description').textContent = def.description;
  $('run').replaceChildren(document.createTextNode(def.action + ' →'));
  $('input-label').textContent = def.label || 'Text input';
  $('input').placeholder = def.placeholder || '';
  $('input').style.minHeight = tool === 'timestamp' ? '65px' : '150px';
  $('output').style.minHeight = tool === 'cidr' ? '350px' : tool === 'timestamp' ? '215px' : '145px';
  $('input').required = !['hash', 'diff', 'cleanup', 'cidr'].includes(tool);
  $('file').required = tool === 'hash';
  $('text-fields').hidden = tool === 'hash' || tool === 'cidr'; $('file-fields').hidden = tool !== 'hash';
  $('second-field').hidden = tool !== 'diff'; $('text-fields').classList.toggle('two-columns', tool === 'diff');
  $('operation-field').hidden = !def.operations;
  $('now').hidden = tool !== 'timestamp'; $('apply-result').hidden = tool !== 'cleanup';
  if (tool === 'cidr') {
    $('subnet-mode').value = 'hosts'; $('subnet-devices').value = '50'; $('subnet-gateways').value = '1'; $('subnet-extra').value = '0'; $('subnet-cidr').value = '192.168.1.10/24';
  }
  updateSubnetMode();
  $('operation').replaceChildren(...(def.operations || []).map(([value, label]) => new Option(label, value)));
  document.querySelectorAll('[data-tool]').forEach(link => {
    if (link.dataset.tool === tool) link.setAttribute('aria-current', 'page');
    else link.removeAttribute('aria-current');
  });
}
function route() {
  const key = location.hash.slice(1);
  show(definitions[key] ? key : 'diff');
}
document.querySelectorAll('[data-tool]').forEach(link => link.addEventListener('click', event => {
  event.preventDefault();
  const tool = link.dataset.tool;
  if (location.hash !== '#' + tool) history.pushState(null, '', '#' + tool);
  if (active !== tool) show(tool);
}));
window.addEventListener('hashchange', route);
window.addEventListener('popstate', route);
show(definitions[location.hash.slice(1)] ? location.hash.slice(1) : 'diff');
$('clear').addEventListener('click', () => { clear(); (active === 'cidr' ? $('subnet-mode') : active === 'hash' ? $('file') : $('input')).focus(); });
$('tool-form').addEventListener('input', () => {
  // Invalidate pending hashes and results whenever their inputs change.
  invalidateWork(); $('output').value = ''; $('copy').disabled = true;
  $('apply-result').disabled = true; $('run').disabled = false; status('');
});
$('tool-form').addEventListener('submit', async event => {
  event.preventDefault();
  invalidateWork();
  const token = generation, tool = active;
  $('output').value = ''; $('copy').disabled = true; $('apply-result').disabled = true; status(''); $('run').disabled = true;
  try {
    let result, message = 'Done. Processed locally.', mismatch = false;
    switch (tool) {
      case 'cidr': {
        const reverse = $('subnet-mode').value === 'hosts';
        const subnet = reverse ? planSubnet({ devices: $('subnet-devices').value, gateways: $('subnet-gateways').value, extra: $('subnet-extra').value, ip: $('subnet-ip').value }) : calculateCIDR($('subnet-cidr').value);
        result = formatSubnet(subnet);
        $('subnet-result-label').textContent = reverse ? 'SMALLEST STANDARD IPv4 SUBNET' : 'SUBNET CONTAINING YOUR ADDRESS';
        $('subnet-answer').textContent = reverse ? `/${subnet.prefix}` : subnet.cidr;
        const number = n => n.toLocaleString('en-US');
        $('subnet-capacity').textContent = reverse ? `${number(subnet.required)} required · ${number(subnet.usable)} usable · ${number(subnet.spare)} spare` : `${subnet.mask} · ${number(subnet.usable)} usable addresses`;
        $('subnet-explanation').textContent = reverse ? (subnet.smaller ? `A /${subnet.smaller.prefix} has ${number(subnet.smaller.usable)} usable addresses, so it is too small.` : 'A /30 is the smallest standard LAN subnet. /31 and /32 are special-use prefixes.') : subnet.model;
        $('subnet-result').hidden = false;
        break;
      }
      case 'yaml': status('Formatting YAML locally in the background…'); result = await yamlRunner.run($('input').value); message = 'Valid YAML. Formatted with 2-space indentation.'; break;
      case 'json': result = formatJSON($('input').value, $('operation').value === 'compact'); message = 'Valid JSON. ' + ($('operation').value === 'compact' ? 'Minified.' : 'Formatted.'); break;
      case 'diff': {
        $('cancel-diff').hidden = false; status('Comparing locally in the background…');
        if (fileMode()) {
          $('diff-progress').hidden = false; $('diff-progress').removeAttribute('value');
          const summary = await fileRunner.run($('diff-before-file').files[0], $('diff-after-file').files[0], progress => {
            if (token !== generation) return;
            if (progress.loaded === null) $('diff-progress').removeAttribute('value');
            else $('diff-progress').value = progress.total ? progress.loaded * 100 / progress.total : 100;
            status(progress.stage + (progress.loaded === null ? '…' : ` · ${Math.round($('diff-progress').value)}%`));
          });
          if (token !== generation) return;
          fileView.show(summary); $('file-export').disabled = false; result = '';
          message = `${summary.added} added · ${summary.removed} removed · ${summary.rows} result rows. Preview and download normalize CRLF to LF.`;
        } else {
          const diff = await diffRunner.run($('input').value, $('second').value);
          if (token !== generation) return;
          textDiff = new TextDiffModel(diff.text); fileView.show(textDiff.summary); $('file-export').disabled = false;
          result = diff.text; message = diff.added || diff.removed ? `${diff.added} added · ${diff.removed} removed` : 'The texts are identical.';
        }
        break;
      }
      case 'timestamp': result = Object.entries(convertTimestamp($('input').value, $('operation').value)).map(([label, value]) => `${label.padEnd(18)} ${value}`).join('\n'); break;
      case 'cleanup': result = cleanupText($('input').value, $('operation').value); message = $('operation').value === 'reveal' ? 'Whitespace and hidden characters are shown as labeled markers.' : 'Text cleaned locally. Output uses LF line endings.'; break;
      case 'encoding': result = encode($('input').value, $('operation').value); break;
      case 'hash': {
        const file = $('file').files[0], algorithm = $('operation').value, expected = $('expected').value.trim().toLowerCase();
        if (!file) throw new Error('Choose a file first.');
        if (file.size > 100 * 1024 * 1024) throw new Error('Choose a file up to 100 MiB.');
        if (expected && !new RegExp(`^[a-f0-9]{${HASH_HEX_LENGTHS[algorithm]}}$`).test(expected)) throw new Error(`Expected hash must be a ${algorithm} hexadecimal digest.`);
        if (!globalThis.crypto?.subtle) throw new Error('File hashing requires HTTPS or localhost in a supported browser.');
        status('Calculating locally…');
        result = await hashBytes(await file.arrayBuffer(), algorithm);
        mismatch = Boolean(expected && result !== expected);
        message = expected ? (result === expected ? 'Match — the file matches the expected hash.' : 'Mismatch — the file does not match the expected hash.') : `${algorithm} calculated for ${file.name}.`;
        break;
      }
    }
    if (token !== generation) return;
    $('output').value = result; $('copy').disabled = !result; $('apply-result').disabled = tool !== 'cleanup'; status(message, mismatch);
  } catch (error) {
    if (token === generation) status(error.message || 'Unable to process this input.', error.name !== 'AbortError');
  } finally { if (token === generation) { $('run').disabled = false; $('cancel-diff').hidden = true; $('diff-progress').hidden = true; } }
});
$('copy').addEventListener('click', async () => {
  try { await navigator.clipboard.writeText($('output').value); status('Result copied.'); }
  catch { $('output').hidden = false; $('output').focus(); $('output').select(); status('Select and copy the result using your keyboard.'); }
});

$('operation').addEventListener('change', () => {
  if (active === 'timestamp') {
    $('input').placeholder = ({ 'unix-s': '1735689600', 'unix-ms': '1735689600000', iso: '2026-12-05T10:30:00+01:00', utc: '2026-12-05 09:30:00', local: '2026-12-05 10:30:00' })[$('operation').value];
  }
});
$('now').addEventListener('click', () => {
  $('operation').value = 'unix-ms'; $('operation').dispatchEvent(new Event('change')); $('input').value = String(Date.now());
  $('input').dispatchEvent(new Event('input', { bubbles: true }));
  $('tool-form').requestSubmit();
});
$('apply-result').addEventListener('click', () => {
  $('input').value = $('output').value;
  $('input').dispatchEvent(new Event('input', { bubbles: true }));
  $('input').focus(); status('Result moved to input. Choose another cleanup operation to continue.');
});

$('cancel-diff').addEventListener('click', () => { diffRunner.cancel(); fileRunner.cancel(); fileView.reset(); });
window.addEventListener('pagehide', () => { yamlRunner.cancel(); diffRunner.cancel(); fileRunner.cancel(); });
$('diff-source').addEventListener('change', updateDiffMode);
$('subnet-mode').addEventListener('change', updateSubnetMode);
$('file-export').addEventListener('click', async () => {
  const token = generation;
  $('file-export').disabled = true; $('run').disabled = true; $('cancel-diff').hidden = false;
  $('diff-progress').hidden = false; $('diff-progress').removeAttribute('value'); status('Preparing the full comparison locally…');
  try {
    const blob = textDiff ? new Blob([$('output').value], { type: 'text/plain;charset=utf-8' }) : await fileRunner.exportBlob();
    if (token !== generation) return;
    const url = URL.createObjectURL(blob), link = document.createElement('a');
    link.href = url; link.download = 'comparison.diff.txt'; document.body.append(link); link.click(); link.remove();
    setTimeout(() => URL.revokeObjectURL(url), 30000); status('Full comparison download started. Your original files are untouched.');
  } catch (error) {
    if (token === generation) { fileRunner.cancel(); fileView.reset(); status(error.message, error.name !== 'AbortError'); }
  } finally {
    if (token === generation) { $('file-export').disabled = !textDiff && !fileRunner.worker; $('run').disabled = false; $('cancel-diff').hidden = true; $('diff-progress').hidden = true; }
  }
});

for (const button of document.querySelectorAll('[data-copy-command]')) {
  button.addEventListener('click', async () => {
    const command = document.getElementById(button.dataset.copyCommand);
    try {
      await navigator.clipboard.writeText(command.textContent);
      button.textContent = 'Copied';
      setTimeout(() => { button.textContent = 'Copy'; }, 2000);
    } catch {
      const selection = window.getSelection(), range = document.createRange();
      range.selectNodeContents(command);
      selection.removeAllRanges(); selection.addRange(range);
      command.focus();
      button.textContent = 'Copy selected text';
    }
  });
}
