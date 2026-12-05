import { test } from 'node:test';
import assert from 'node:assert/strict';
import { decodeFile, encodeFile, detectLanguage, safeName, validateDrafts, MAX_FILE_BYTES, MAX_DRAFT_BYTES } from '../editor/src/files.mjs';

test('Text files preserve Unicode, byte-order marks and line endings on round trip', () => {
  const text = '# España 😀\nline two\n';
  for (const encoding of ['utf-8', 'utf-8-bom', 'utf-16le', 'utf-16be']) {
    for (const eol of ['LF', 'CRLF', 'CR']) {
      const bytes = encodeFile(text, encoding, eol), decoded = decodeFile(bytes);
      assert.equal(decoded.text, text); assert.equal(decoded.encoding, encoding); assert.equal(decoded.eol, eol);
      assert.deepEqual(encodeFile(decoded.text, decoded.encoding, decoded.eol), bytes);
    }
  }
  assert.equal(decodeFile(new Uint8Array()).text, '');
  assert.equal(decodeFile(new TextEncoder().encode('a\r\nb\nc\r')).mixed, true);
  assert.equal(decodeFile(new TextEncoder().encode('a\r\nb\n')).eol, 'CRLF');
  assert.equal(decodeFile(encodeFile('\ufeffinside', 'utf-8-bom', 'LF')).text, '\ufeffinside');
});
test('Binary, malformed and oversized files are rejected instead of silently corrupted', () => {
  for (const bytes of [new Uint8Array([0]), new Uint8Array([0xff]), new Uint8Array([0xff, 0xfe, 0x61])]) assert.throws(() => decodeFile(bytes));
  assert.throws(() => decodeFile(new Uint8Array(MAX_FILE_BYTES + 1)));
  assert.throws(() => encodeFile('a', 'windows-1252', 'LF'));
  assert.throws(() => encodeFile('a', 'utf-8', 'unknown'));
});
test('Language detection and download names remain predictable', () => {
  for (const [name, mode] of [['SCRIPT.PS1', 'powershell'], ['config.yml', 'yaml'], ['test.sh', 'shell'], ['app.tsx', 'typescript'], ['notes.md', 'markdown'], ['file', 'text']]) assert.equal(detectLanguage(name), mode);
  assert.equal(safeName('../../file.ps1'), '.._.._file.ps1');
  assert.equal(safeName('..'), 'Untitled.txt');
  assert.equal(safeName('bad\0name'), 'bad_name');
});
test('Recovery validates schema, size, names and line endings', () => {
  const tab = { name: 'test.ps1', text: 'a\r\nb', encoding: 'utf-8', eol: 'CRLF', language: 'auto' };
  assert.equal(validateDrafts(JSON.stringify({ version: 1, tabs: [tab] }))[0].text, 'a\nb');
  for (const data of [{ version: 2, tabs: [tab] }, { version: 1, tabs: [] }, { version: 1, tabs: [{ ...tab, encoding: 'bad' }] }, { version: 1, tabs: Array(31).fill(tab) }]) assert.throws(() => validateDrafts(JSON.stringify(data)));
  assert.throws(() => validateDrafts(' '.repeat(MAX_DRAFT_BYTES + 1)));
  assert.throws(() => validateDrafts('null'));
});
