import { test } from 'node:test';
import assert from 'node:assert/strict';
import { formatJSON, encode, compareText, calculateCIDR, hashBytes } from '../browser/tools.mjs';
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
  assert.throws(() => compareText('\n'.repeat(1001), ''));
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
  await assert.rejects(() => hashBytes(new Uint8Array(), 'MD5'));
});
