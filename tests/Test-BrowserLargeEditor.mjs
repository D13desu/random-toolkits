import { test } from 'node:test';
import assert from 'node:assert/strict';
import { LargeFileSession, MAX_LARGE_FILE_BYTES, LARGE_PAGE_BYTES, SAVE_CHUNK_BYTES, MAX_EDITED_PAGE_BYTES, MAX_PATCH_BYTES } from '../editor/src/large-files.mjs';

const asText = bytes => new TextDecoder('utf-8', { ignoreBOM: true }).decode(bytes);
function captureWriter() {
  return { parts: [], async write(bytes) { this.parts.push(bytes.slice()); }, async close() { this.closed = true; }, async abort() { this.aborted = true; } };
}
test('Page edits preserve BOM, mixed newline bytes, and multibyte Unicode outside changed spans', async () => {
  const source = '\ufeffone\r\nEspaña 😀\nlast\rend';
  const session = new LargeFileSession(new Blob([source])); let page = await session.page(0);
  assert.equal(page.text, 'one\nEspaña 😀\nlast\nend');
  const start = page.text.indexOf('España');
  page = session.edit(page, [{ from: start, to: start + 'España'.length, text: '日本' }]);
  assert.equal(asText(page.bytes), source.replace('España', '日本'));
  page = session.edit(page, [{ from: 0, to: 0, text: 'new\n' }]);
  const expected = '\ufeffnew\r\n' + source.slice(1).replace('España', '日本');
  assert.equal(asText(page.bytes), expected);
  const writer = captureWriter(); await session.saveTo(writer);
  assert.equal(await new Blob(writer.parts).text(), expected.slice(1)); // Text decoding strips a leading BOM.
  assert.equal(new Uint8Array(await new Blob(writer.parts).arrayBuffer())[0], 0xef);
  assert.equal(writer.closed, true); assert.equal(session.dirty, false);
  assert.equal(asText((await session.page(0)).bytes), expected);
});
test('UTF-8 and CRLF page boundaries do not split characters or newline pairs', async () => {
  for (const tail of ['😀x', '\r\nx', 'éx']) {
    const source = 'a'.repeat(LARGE_PAGE_BYTES - 1) + tail + 'z'.repeat(12);
    const session = new LargeFileSession(new Blob([source]));
    const first = await session.page(0), second = await session.page(1);
    assert.equal(first.end, second.start);
    assert.equal(asText(first.bytes) + asText(second.bytes), source);
    assert.ok(!first.text.endsWith('\r')); // A CRLF pair belongs to just one page.
    session.edit(second, [{ from: 0, to: 0, text: 'insert' }]);
    const writer = captureWriter(); await session.saveTo(writer);
    const expected = source.slice(0, asText(first.bytes).length) + 'insert' + source.slice(asText(first.bytes).length);
    assert.equal(await new Blob(writer.parts).text(), expected);
  }
});
test('Staged byte patches remain small, revert correctly, and track saved state', async () => {
  const session = new LargeFileSession(new Blob(['a'.repeat(LARGE_PAGE_BYTES) + 'b'.repeat(20)]));
  let first = await session.page(0);
  first = session.edit(first, [{ from: 10, to: 11, text: 'z' }]);
  assert.equal(session.patchBytes, 1); assert.equal(session.dirty, true);
  const writer = captureWriter(); await session.saveTo(writer); assert.equal(session.dirty, false);
  first = session.edit(first, [{ from: 10, to: 11, text: 'a' }]); assert.equal(session.dirty, true);
  first = session.edit(first, [{ from: 10, to: 11, text: 'z' }]); assert.equal(session.dirty, false);
  assert.equal((await session.page(1)).text, 'b'.repeat(20));
});
test('Unsupported data, unsafe edits and resource limits fail without staging corrupt bytes', async () => {
  assert.throws(() => new LargeFileSession({ size: MAX_LARGE_FILE_BYTES + 1, slice() {} }), /1 GiB/);
  const session = new LargeFileSession(new Blob(['😀'])), page = await session.page(0);
  assert.throws(() => session.edit(page, [{ from: 1, to: 2, text: '' }]), /Unicode/);
  assert.throws(() => session.edit(page, [{ from: 0, to: 0, text: '\ud800' }]), /Unicode/);
  assert.throws(() => session.edit(page, [{ from: 0, to: 0, text: 'a'.repeat(MAX_EDITED_PAGE_BYTES) }]), /1 MiB/);
  assert.equal(session.dirty, false);
  await assert.rejects(new LargeFileSession(new Blob([new Uint8Array([0xff])])).page(0), /UTF-8/);
  await assert.rejects(new LargeFileSession(new Blob(['\0'])).page(0), /binary/);
});
test('A 1 GiB virtual source opens distant pages and streams a full save in bounded chunks', async () => {
  let largestRead = 0, largestWrite = 0, written = 0, closed = false;
  const file = { size: MAX_LARGE_FILE_BYTES, slice(start, end) { largestRead = Math.max(largestRead, end - start); return { arrayBuffer: async () => new Uint8Array(end - start).fill(97).buffer }; } };
  const session = new LargeFileSession(file), last = await session.page(session.pages - 1);
  assert.throws(() => session.edit(last, [{ from: 0, to: 0, text: 'extra' }]), /1 GiB/);
  session.edit(last, [{ from: 0, to: 1, text: 'z' }]); assert.equal(session.patchBytes, 1);
  await session.saveTo({ async write(bytes) { largestWrite = Math.max(largestWrite, bytes.length); written += bytes.length; }, async close() { closed = true; }, async abort() { throw new Error('Unexpected abort'); } });
  assert.equal(written, 1024 ** 3); assert.ok(largestRead <= SAVE_CHUNK_BYTES); assert.ok(largestWrite <= SAVE_CHUNK_BYTES);
  assert.equal(closed, true); assert.equal(session.dirty, false);
});
test('Cancellation and write/UTF-8 failures abort destination writes and retain staged changes', async () => {
  const session = new LargeFileSession(new Blob(['original'])); session.edit(await session.page(0), [{ from: 0, to: 1, text: 'O' }]);
  const controller = new AbortController(), canceled = captureWriter();
  await assert.rejects(session.saveTo(canceled, { signal: controller.signal, progress: () => controller.abort() }), { name: 'AbortError' });
  assert.equal(canceled.aborted, true); assert.notEqual(canceled.closed, true); assert.equal(session.dirty, true);
  const failure = captureWriter(); failure.write = async () => { throw new Error('Disk full'); };
  await assert.rejects(session.saveTo(failure), /Disk full/); assert.equal(failure.aborted, true); assert.equal(session.dirty, true);
  const closeFailure = captureWriter(); closeFailure.close = async () => { throw new Error('Commit failed'); };
  await assert.rejects(session.saveTo(closeFailure), /Commit failed/); assert.equal(closeFailure.aborted, true); assert.equal(session.dirty, true);
  const invalid = new LargeFileSession(new Blob(['valid\n', new Uint8Array([0xff])]));
  const writer = captureWriter(); await assert.rejects(invalid.saveTo(writer), /invalid UTF-8/); assert.equal(writer.aborted, true); assert.notEqual(writer.closed, true);
});
test('Edits made after a save snapshot remain unsaved', async () => {
  const session = new LargeFileSession(new Blob(['abc'])); let page = session.edit(await session.page(0), [{ from: 0, to: 1, text: 'A' }]);
  const writer = captureWriter(), originalWrite = writer.write;
  writer.write = async function(bytes) { await originalWrite.call(this, bytes); if (session.outputSize === 3) { page = session.edit(page, [{ from: 3, to: 3, text: 'd' }]); } };
  await session.saveTo(writer);
  assert.equal(await new Blob(writer.parts).text(), 'Abc'); assert.equal(session.dirty, true);
});

test('Byte-level undo restores mixed newlines and preferred insertion endings survive navigation', async () => {
  const session = new LargeFileSession(new Blob(['a\r\nb\nc\r']));
  const original = await session.page(0);
  let page = session.edit(original, [{ from: 0, to: original.text.length, text: 'plain' }]);
  page = await session.page(0);
  page = session.edit(page, [{ from: page.text.length, to: page.text.length, text: '\n' }]);
  assert.equal(asText(page.bytes), 'plain\r\n');
  page = session.replacePageBytes(page, original.bytes);
  assert.equal(asText(page.bytes), 'a\r\nb\nc\r'); assert.equal(session.dirty, false);
});

test('Minimal patches stream correctly even when their edges split a UTF-8 byte sequence', async () => {
  const session = new LargeFileSession(new Blob(['éX']));
  session.edit(await session.page(0), [{ from: 0, to: 1, text: 'è' }]);
  assert.equal(session.patches.get(0).start, 1);
  const writer = captureWriter(); await session.saveTo(writer);
  assert.equal(await new Blob(writer.parts).text(), 'èX');
});
test('Preflight validation has no side effects and staged edit memory is bounded', async () => {
  const session = new LargeFileSession(new Blob(['x'.repeat(LARGE_PAGE_BYTES * 45)]));
  const first = await session.page(0);
  session.edit(first, [{ from: 0, to: 0, text: 'preview' }], { commit: false });
  assert.equal(session.dirty, false); assert.equal(session.patchBytes, 0);
  const insertion = 'y'.repeat(768 * 1024);
  let rejected = false;
  for (let index = 0; index < session.pages; index++) {
    const page = await session.page(index);
    try { session.edit(page, [{ from: 0, to: 0, text: insertion }]); }
    catch (error) { assert.match(error.message, /32 MiB/); assert.equal(session.patches.has(index), false); rejected = true; break; }
  }
  assert.equal(rejected, true); assert.ok(session.patchBytes <= MAX_PATCH_BYTES);
});
