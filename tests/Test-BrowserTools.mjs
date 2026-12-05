import { YAMLRunner } from '../browser/yaml-client.mjs';
import { formatYAML } from '../browser/yaml-engine.mjs';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { formatJSON, encode, compareText, calculateCIDR, hashBytes, convertTimestamp, parseTimestamp, cleanupText } from '../browser/tools.mjs';
test('JSON formats, minifies and rejects malformed input', () => {
  assert.equal(formatJSON('{"a":[1,true]}'), '{\n  "a": [\n    1,\n    true\n  ]\n}');
  assert.equal(formatJSON(' { "a": 1 } ', true), '{"a":1}');
  assert.throws(() => formatJSON('{bad}'));
  assert.throws(() => formatJSON('{"id":9007199254740993}'));
  assert.throws(() => formatJSON('1e400'));
});
test('Base64 preserves Unicode and rejects invalid text', () => {
  for (const value of ['hello', 'España 😀 漢字', '', '\0\n']) assert.equal(encode(encode(value, 'base64-encode'), 'base64-decode'), value);
  assert.throws(() => encode('!!!', 'base64-decode'));
  assert.throws(() => encode('/w==', 'base64-decode'));
  const value = 'a&b=c /ñ?';
  assert.equal(encode(encode(value, 'url-encode'), 'url-decode'), value);
  assert.throws(() => encode('%XX', 'url-decode'));
});
test('Diff produces a reversible line comparison including blank lines', () => {
  const diff = compareText('alpha\nbeta\n', 'alpha\ngamma\n');
  assert.equal(diff.text, '  alpha\n- beta\n+ gamma\n  ');
  assert.equal(diff.added, 1); assert.equal(diff.removed, 1);
  assert.equal(compareText('a\r\nb', 'a\nb').removed, 0);
  assert.equal(compareText('', '').text, '');
  assert.equal(compareText('', 'new').text, '+ new');
  assert.equal(compareText('\n'.repeat(1001), '').removed, 1002);
});
test('CIDR handles IPv4 boundaries, /31 and /32 without signed overflow', () => {
  assert.equal(calculateCIDR('192.168.1.42/24').Network, '192.168.1.0/24');
  assert.equal(calculateCIDR('192.168.1.42/24')['Usable addresses'], '254');
  assert.equal(calculateCIDR('255.255.255.255/0')['Total addresses'], '4294967296');
  assert.equal(calculateCIDR('255.255.255.255/32')['Usable range'], '255.255.255.255 – 255.255.255.255');
  assert.equal(calculateCIDR('10.0.0.3/31')['Usable range'], '10.0.0.2 – 10.0.0.3');
  for (const input of ['300.0.0.1/24', '1.2.3.4/33', '01.2.3.4/24', '::1/128', '1.2.3.4']) assert.throws(() => calculateCIDR(input));
});
test('File hashing matches published digest vectors', async () => {
  assert.equal(await hashBytes(new TextEncoder().encode('abc')), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
  assert.equal(await hashBytes(new Uint8Array()), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
  assert.equal((await hashBytes(new Uint8Array(), 'SHA-512')).length, 128);
  assert.equal(await hashBytes(new TextEncoder().encode('abc'), 'SHA-1'), 'a9993e364706816aba3e25717850c26c9cd0d89d');
  assert.equal(await hashBytes(new Uint8Array(), 'SHA-1'), 'da39a3ee5e6b4b0d3255bfef95601890afd80709');
  assert.equal(await hashBytes(new TextEncoder().encode('abc'), 'MD5'), '900150983cd24fb0d6963f7d28e17f72');
  assert.equal(await hashBytes(new Uint8Array(), 'MD5'), 'd41d8cd98f00b204e9800998ecf8427e');
  // Padding boundaries, binary data, byte-offset views and multiple 1 MiB batches.
  for (const length of [55, 56, 63, 64, 65, 1024 * 1024 + 97]) {
    const bytes = Uint8Array.from({ length: length + 8 }, (_, i) => i % 256).subarray(3, length + 3);
    for (const algorithm of ['MD5', 'SHA-1']) {
      assert.equal(await hashBytes(bytes, algorithm), createHash(algorithm.toLowerCase().replace('-', '')).update(bytes).digest('hex'));
    }
  }
  await assert.rejects(() => hashBytes(new Uint8Array(), 'SHA-999'));
});

test('Timestamps use explicit units and preserve negative/fractional epoch values', () => {
  assert.throws(() => parseTimestamp('1'.repeat(129), 'unix-ms'));
  assert.equal(convertTimestamp('0', 'unix-s').UTC, '1970-01-01T00:00:00.000Z');
  assert.equal(convertTimestamp('1735689600', 'unix-s').UTC, '2025-01-01T00:00:00.000Z');
  assert.equal(convertTimestamp('1735689600000', 'unix-ms').UTC, '2025-01-01T00:00:00.000Z');
  assert.equal(convertTimestamp('-0.001', 'unix-s')['Unix milliseconds'], '-1');
  assert.equal(convertTimestamp('-1', 'unix-ms')['Unix seconds'], '-0.001');
  assert.equal(convertTimestamp('1.01', 'unix-s')['Unix milliseconds'], '1010');
  assert.equal(convertTimestamp('8640000000000000', 'unix-ms').UTC, '+275760-09-13T00:00:00.000Z');
  for (const [value, mode] of [['1.0001', 'unix-s'], ['1e3', 'unix-s'], ['1.5', 'unix-ms'], ['8640000000000001', 'unix-ms'], ['9007199254740993', 'unix-s'], ['', 'unix-s']]) assert.throws(() => parseTimestamp(value, mode));
});
test('Calendar conversion validates dates and requires an ISO zone', () => {
  assert.equal(convertTimestamp('2024-02-29T23:59:59.999-05:30', 'iso').UTC, '2024-03-01T05:29:59.999Z');
  assert.equal(convertTimestamp('2026-12-05 09:30', 'utc').UTC, '2026-12-05T09:30:00.000Z');
  assert.equal(convertTimestamp('0099-01-01 00:00:00', 'utc').UTC, '0099-01-01T00:00:00.000Z');
  for (const value of ['2025-02-29 12:00', '2026-04-31 12:00', '2026-12-05 24:00', '2026-12-05 10:60', '2026-12-05 10:30:60']) assert.throws(() => parseTimestamp(value, 'utc'));
  for (const value of ['2026-12-05T10:30:00', '2026-12-05T10:30:00+24:00', '2026-12-05T10:30:00+01:60']) assert.throws(() => parseTimestamp(value, 'iso'));
});
test('Local calendar parsing detects DST gaps and repeated times, including half-hour changes', () => {
  const moduleURL = new URL('../browser/tools.mjs', import.meta.url).href;
  for (const [zone, gap, fold, ordinary, expected] of [
    ['Europe/Madrid', '2026-03-29 02:30', '2026-10-25 02:30', '2026-12-05 10:30', '2026-12-05T09:30:00.000Z'],
    ['Australia/Lord_Howe', '2026-10-04 02:15', '2026-04-05 01:45', '2026-12-05 10:30', '2026-12-04T23:30:00.000Z']
  ]) {
    const script = `import assert from 'node:assert/strict'; import { convertTimestamp, parseTimestamp } from ${JSON.stringify(moduleURL)};
      assert.throws(() => parseTimestamp(${JSON.stringify(gap)}, 'local'), /does not exist/);
      assert.throws(() => parseTimestamp(${JSON.stringify(fold)}, 'local'), /occurs twice/);
      assert.equal(convertTimestamp(${JSON.stringify(ordinary)}, 'local').UTC, ${JSON.stringify(expected)});`;
    const child = spawnSync(process.execPath, ['--input-type=module', '-e', script], { env: { ...process.env, TZ: zone }, encoding: 'utf8' });
    assert.equal(child.status, 0, child.stderr || child.error?.message);
  }
});
test('Cleanup preserves meaningful lines and stable duplicate ordering', () => {
  assert.equal(cleanupText('file10\r\nFile2\r\nfile1\r\n', 'sort-asc'), 'file1\nFile2\nfile10\n');
  assert.equal(cleanupText('a\nb\n', 'sort-desc'), 'b\na\n');
  assert.equal(cleanupText('a\nA\na\nb\n', 'unique'), 'a\nA\nb\n');
  assert.equal(cleanupText('a\nA\na\nb\n', 'unique-insensitive'), 'a\nb\n');
  assert.equal(cleanupText('a\na', 'unique'), 'a');
  assert.equal(cleanupText('b\na\n\n', 'sort-asc'), '\na\nb\n');
  assert.equal(cleanupText('', 'sort-asc'), '');
});
test('Cleanup whitespace, Unicode case and visible markers remain explicit', () => {
  assert.equal(cleanupText('  a \t\n\tb  ', 'trim-lines'), 'a\nb');
  assert.equal(cleanupText('  a \t\n\tb  ', 'trim-trailing'), '  a\n\tb');
  assert.equal(cleanupText(' \n\t\na\n', 'remove-blank'), 'a\n');
  assert.equal(cleanupText(' \n\t\n', 'remove-blank'), '');
  assert.equal(cleanupText('a  \tb\nc', 'collapse'), 'a b\nc');
  assert.equal(cleanupText('España 😀', 'upper'), 'ESPAÑA 😀');
  assert.equal(cleanupText('ESPAÑA 😀', 'lower'), 'españa 😀');
  assert.equal(cleanupText('a\r\nb\rc', 'lf'), 'a\nb\nc');
  assert.equal(cleanupText('a\t\u00a0\u200b\u202e\r\n', 'reveal'), 'a[TAB][NBSP][ZERO WIDTH SPACE][RIGHT-TO-LEFT OVERRIDE][CR][LF]\n');
  assert.equal(cleanupText('\0\u2028', 'reveal'), '[U+0000][U+2028]');
  assert.throws(() => cleanupText('a'.repeat(1024 * 1024 + 1), 'upper'));
  assert.throws(() => cleanupText('a', 'unknown'));
});


test('YAML formatting preserves comments, exact integers, anchors and multiple documents', () => {
  const input = '# services\nbase: &base {port: 443, hosts: [web, api]}\ncopy: *base\nid: 9007199254740993123\nquoted: "yes"\n';
  const output = formatYAML(input);
  assert.match(output, /# services/);
  assert.match(output, /base: &base\n  port: 443\n  hosts:\n    - web\n    - api/);
  assert.match(output, /copy: \*base/);
  assert.match(output, /id: 9007199254740993123/);
  assert.match(output, /quoted: "yes"/);
  assert.equal(formatYAML(output), output);
  assert.equal(formatYAML('---\na: 1\n---\nb: 2\n'), '---\na: 1\n---\nb: 2\n');
  assert.equal(formatYAML('# only a comment\n'), '# only a comment\n');
  assert.equal(formatYAML(''), '');
  assert.equal(formatYAML('script: |\n  echo hello\n  echo world\n'), 'script: |\n  echo hello\n  echo world\n');
});
test('YAML rejects syntax errors, duplicate keys, unknown tags and oversized UTF-8 input', () => {
  for (const input of ['a: [one, two', 'a: 1\na: 2', 'a: !unknown value', 'a: *missing']) assert.throws(() => formatYAML(input));
  assert.throws(() => formatYAML('a'.repeat(1024 * 1024 + 1)), /1 MiB/);
  assert.throws(() => formatYAML('é'.repeat(600000)), /1 MiB/);
});


test('YAML workers release resources on success, cancellation, timeout and unsupported browsers', async () => {
  const workers = [];
  class Worker {
    constructor() { workers.push(this); }
    postMessage(input) { this.input = input; }
    terminate() { this.terminated = true; }
  }
  const runner = new YAMLRunner({ WorkerClass: Worker });
  const result = runner.run('a: 1');
  workers[0].onmessage({ data: { ok: true, result: 'a: 1\n' } });
  assert.equal(await result, 'a: 1\n'); assert.equal(workers[0].terminated, true);
  const canceled = assert.rejects(runner.run('b: 2'), { name: 'AbortError' });
  runner.cancel(); await canceled; assert.equal(workers[1].terminated, true);
  const next = runner.run('c: 3');
  workers[1].onmessage({ data: { ok: true, result: 'stale' } });
  assert.notEqual(runner.pending, null);
  workers[2].onmessage({ data: { ok: true, result: 'c: 3\n' } });
  assert.equal(await next, 'c: 3\n');
  const timeout = new YAMLRunner({ WorkerClass: Worker, timeoutMs: 1 });
  await assert.rejects(timeout.run('a: 1'), /exceeded/); assert.equal(workers[3].terminated, true);
  await assert.rejects(new YAMLRunner({ WorkerClass: null }).run('a: 1'), /Web Worker/);
});
