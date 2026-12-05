import { test } from 'node:test';
import assert from 'node:assert/strict';
import { compareFiles, readFileLines, FileDiffResult, MAX_FILE_BYTES, PREVIEW_CHARACTERS } from '../browser/file-diff-engine.mjs';
import { compareText } from '../browser/diff-engine.mjs';
import { FileDiffRunner } from '../browser/file-diff-client.mjs';

test('Chunked UTF-8 reads preserve Unicode, CRLF boundaries, blank lines and trailing newlines', async () => {
  for (const text of ['', '\n', 'a\n', 'a\r\nb\r\n', 'España 😀\n漢字\n', '\ufeffBOM\n', 'lone\rCR']) {
    const expected = text.replace(/^\ufeff/, '').replace(/\r\n/g, '\n');
    const lines = expected === '' ? [] : expected.split('\n');
    for (const chunkBytes of [1, 2, 7]) assert.deepEqual(await readFileLines(new Blob([text]), { chunkBytes }), lines);
  }
  await assert.rejects(readFileLines(new Blob([new Uint8Array([0xff])])), /encoding/);
  await assert.rejects(readFileLines(new Blob(['binary\0'])), /binary/);
  await assert.rejects(readFileLines(new Blob(['a\nb\nc']), { maxLines: 2 }), /lines/);
  await assert.rejects(compareFiles({ size: MAX_FILE_BYTES + 1, slice() {} }, new Blob()), /50 MiB/);
  await assert.rejects(compareFiles(new Blob(['a']), new Blob(['b']), { timeoutMs: 0 }), /processing-time/);
});
test('File previews and exports agree with the text diff, including source line numbers', async () => {
  for (const [before, after] of [['', ''], ['a\nb\n', 'a\nc\n'], ['same\n\nend', 'same\nend\n'], ['', 'added'], ['removed', ''], ['😀\r\n', '😀\n']]) {
    const result = await compareFiles(new Blob([before]), new Blob([after]));
    const expected = compareText(before, after);
    assert.equal(result.added, expected.added); assert.equal(result.removed, expected.removed);
    assert.equal(await result.exportBlob().text(), expected.text);
    const rows = result.range(0, 100);
    assert.equal(rows.length, result.rows);
    assert.deepEqual(rows.filter(row => row.oldLine !== null).map(row => row.oldLine), Array.from({ length: before === '' ? 0 : before.replace(/\r\n/g, '\n').split('\n').length }, (_, i) => i + 1));
    assert.deepEqual(rows.filter(row => row.newLine !== null).map(row => row.newLine), Array.from({ length: after === '' ? 0 : after.replace(/\r\n/g, '\n').split('\n').length }, (_, i) => i + 1));
  }
});
test('Long lines have bounded previews but exports retain their full text', async () => {
  const text = 'a'.repeat(PREVIEW_CHARACTERS - 1) + '😀' + 'b'.repeat(5000);
  const result = await compareFiles(new Blob(), new Blob([text]));
  assert.equal(result.range(0, 1)[0].text, 'a'.repeat(PREVIEW_CHARACTERS - 1));
  assert.equal(result.range(0, 1)[0].truncated, true);
  assert.equal(await result.exportBlob().text(), '+ ' + text);
  assert.throws(() => result.range(0, 101), /range/);
  assert.deepEqual(result.range(100, 1), []);
  assert.equal(new FileDiffResult([]).exportBlob().size, 0);
});
test('Actual 50 MiB files compare in chunks and export beyond the pasted-result limit', async () => {
  const bytes = new Uint8Array(MAX_FILE_BYTES).fill(97);
  for (let i = 0; i < bytes.length / 128; i++) {
    const id = String(i).padStart(8, '0');
    for (let j = 0; j < 8; j++) bytes[i * 128 + j] = id.charCodeAt(j);
    bytes[i * 128 + 127] = 10;
  }
  const before = new Blob([bytes]);
  const changedLine = 200000; bytes[changedLine * 128 + 9] = 98;
  const after = new Blob([bytes]);
  // Fail if the implementation tries to read the entire file in one call.
  before.arrayBuffer = after.arrayBuffer = () => { throw new Error('Unchunked file read'); };
  let progressEvents = 0;
  const result = await compareFiles(before, after, { progress: () => progressEvents++ });
  assert.equal(before.size, 50 * 1024 * 1024); assert.equal(after.size, before.size);
  assert.equal(result.added, 1); assert.equal(result.removed, 1);
  assert.ok(progressEvents >= 100);
  const rows = result.range(changedLine, 2);
  assert.equal(rows[0].kind, 'removed'); assert.equal(rows[1].kind, 'added');
  assert.equal(rows[1].text[9], 'b');
  const blob = result.exportBlob(); assert.ok(blob.size > MAX_FILE_BYTES);
  assert.equal(await blob.slice(0, 5).text(), '  000');
});
function workers() {
  return class {
    static instances = [];
    constructor() { this.constructor.instances.push(this); }
    postMessage(data) { this.sent = data; }
    terminate() { this.terminated = true; }
    send(data) { this.onmessage({ data }); }
  };
}
test('Persistent file workers report progress, serve bounded ranges/export, and terminate on cancel', async () => {
  const WorkerClass = workers(), runner = new FileDiffRunner({ WorkerClass }); let stage;
  const ready = runner.run(new Blob(['a']), new Blob(['b']), progress => { stage = progress.stage; });
  const worker = WorkerClass.instances[0];
  worker.send({ type: 'progress', progress: { stage: 'Reading before file' } }); assert.equal(stage, 'Reading before file');
  worker.send({ type: 'ready', summary: { rows: 2, added: 1, removed: 1 } }); assert.equal((await ready).rows, 2);
  assert.notEqual(worker.terminated, true);
  const range = runner.range(0, 20); worker.send({ type: 'range', id: worker.sent.id, rows: ['preview'] }); assert.deepEqual(await range, ['preview']);
  const exported = runner.exportBlob(); worker.send({ type: 'export', id: worker.sent.id, blob: new Blob(['full']) }); assert.equal(await (await exported).text(), 'full');
  const pending = runner.range(0, 20), rejection = assert.rejects(pending, { name: 'AbortError' }); runner.cancel(); await rejection;
  assert.equal(worker.terminated, true); assert.equal(runner.worker, null);
});
test('File-worker timeout and failures dispose of retained data and pending requests', async () => {
  const WorkerClass = workers(), runner = new FileDiffRunner({ WorkerClass, timeoutMs: 5 });
  await assert.rejects(runner.run(new Blob(), new Blob()), /processing-time/); assert.equal(WorkerClass.instances[0].terminated, true);
  const ready = runner.run(new Blob(), new Blob()); const worker = WorkerClass.instances[1]; worker.send({ type: 'error', error: 'Bad encoding' });
  await assert.rejects(ready, /Bad encoding/); assert.equal(worker.terminated, true);
  await assert.rejects(new FileDiffRunner({ WorkerClass: null }).run(new Blob(), new Blob()), /Worker support/);
});

test('Late file-worker errors/results cannot cancel a replacement comparison', async () => {
  const WorkerClass = workers(), runner = new FileDiffRunner({ WorkerClass });
  const first = runner.run(new Blob(), new Blob()), rejected = assert.rejects(first, { name: 'AbortError' });
  const current = runner.run(new Blob(['a']), new Blob(['b'])); await rejected;
  const [old, replacement] = WorkerClass.instances;
  old.onerror({ preventDefault() {} }); old.send({ type: 'ready', summary: { rows: 999 } });
  assert.equal(runner.worker, replacement);
  replacement.send({ type: 'ready', summary: { rows: 2 } }); assert.equal((await current).rows, 2);
  runner.cancel();
});
