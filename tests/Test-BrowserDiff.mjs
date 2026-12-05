import { TextDiffModel } from '../browser/text-diff-model.mjs';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { compareText } from '../browser/diff-engine.mjs';
import { DiffRunner } from '../browser/diff-client.mjs';
import { MAX_DIFF_INPUT_BYTES } from '../browser/diff-limits.mjs';

const split = text => text === '' ? [] : text.replace(/\r\n/g, '\n').split('\n');
function oracle(a, b) {
  const rows = Array.from({ length: a.length + 1 }, () => new Uint16Array(b.length + 1));
  for (let i = a.length - 1; i >= 0; i--) for (let j = b.length - 1; j >= 0; j--) rows[i][j] = a[i] === b[j] ? 1 + rows[i + 1][j + 1] : Math.max(rows[i + 1][j], rows[i][j + 1]);
  return a.length + b.length - 2 * rows[0][0];
}
test('Myers output reconstructs both texts and has minimal edit counts for repeated/blank lines', () => {
  let seed = 41;
  const random = maximum => { seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0; return seed % maximum; };
  for (let example = 0; example < 500; example++) {
    const sample = () => Array.from({ length: random(25) }, () => ['', 'alpha', 'beta', '😀'][random(4)]).join('\n');
    const before = sample(), after = sample(), result = compareText(before, after);
    const lines = result.text === '' ? [] : result.text.split('\n');
    assert.equal(lines.filter(line => !line.startsWith('+ ')).map(line => line.slice(2)).join('\n'), before);
    assert.equal(lines.filter(line => !line.startsWith('- ')).map(line => line.slice(2)).join('\n'), after);
    assert.equal(result.added, lines.filter(line => line.startsWith('+ ')).length);
    assert.equal(result.removed, lines.filter(line => line.startsWith('- ')).length);
    assert.equal(result.added + result.removed, oracle(split(before), split(after)));
  }
});
test('100,000-line configurations with sparse changes compare without a quadratic table', () => {
  const lines = Array.from({ length: 100000 }, (_, i) => `setting${i}=value`);
  const before = lines.join('\n'); lines[50000] = 'setting50000=updated'; lines.push('new-setting=true');
  const result = compareText(before, lines.join('\n'));
  assert.equal(result.added, 2); assert.equal(result.removed, 1);
  assert.match(result.text, /- setting50000=value\n\+ setting50000=updated/);
});
test('Byte size and processing limits are explicit, including non-ASCII input', () => {
  assert.throws(() => compareText('a'.repeat(MAX_DIFF_INPUT_BYTES + 1), ''), /2 MiB/);
  assert.throws(() => compareText('é'.repeat(MAX_DIFF_INPUT_BYTES / 2 + 1), ''), /2 MiB/);
  assert.throws(() => compareText('a', 'b', { timeoutMs: 0 }), /processing-time limit/);
  assert.deepEqual(compareText('a\r\n', 'a\n'), { text: '  a\n  ', added: 0, removed: 0 });
  assert.equal(compareText('a', 'a\n').added, 1);
});
function workerFactory() {
  return class {
    static instances = [];
    constructor(url, options) { this.url = url; this.options = options; this.constructor.instances.push(this); }
    postMessage(data) { this.input = data; }
    terminate() { this.terminated = true; }
    send(data) { this.onmessage({ data }); }
  };
}
test('Worker completion returns results and releases the worker', async () => {
  const WorkerClass = workerFactory(), runner = new DiffRunner({ WorkerClass });
  const pending = runner.run('before', 'after'), worker = WorkerClass.instances[0];
  assert.equal(worker.options.type, 'module'); assert.match(String(worker.url), /diff-worker.mjs$/);
  assert.deepEqual(worker.input, { before: 'before', after: 'after' });
  worker.send({ ok: true, result: { text: '+ after', added: 1, removed: 0 } });
  assert.equal((await pending).added, 1); assert.equal(worker.terminated, true); assert.equal(runner.pending, null);
});
test('Cancel/restart terminates old work and ignores a late result', async () => {
  const WorkerClass = workerFactory(), runner = new DiffRunner({ WorkerClass });
  const old = runner.run('old', 'old change');
  const rejected = assert.rejects(old, { name: 'AbortError' });
  const current = runner.run('new', 'new change');
  await rejected;
  const [first, second] = WorkerClass.instances; assert.equal(first.terminated, true);
  first.send({ ok: true, result: { text: 'stale' } });
  second.send({ ok: true, result: { text: 'current' } });
  assert.equal((await current).text, 'current');
  const canceled = runner.run('a', 'b'); const cancellation = assert.rejects(canceled, { name: 'AbortError' });
  runner.cancel(); await cancellation; assert.equal(runner.pending, null);
});
test('Timeout, worker failure and unsupported browsers report errors and free resources', async () => {
  const WorkerClass = workerFactory(), runner = new DiffRunner({ WorkerClass, timeoutMs: 5 });
  await assert.rejects(runner.run('a', 'b'), /processing-time limit/);
  assert.equal(WorkerClass.instances[0].terminated, true);
  const failed = runner.run('a', 'b');
  WorkerClass.instances[1].onerror({ preventDefault() {} });
  await assert.rejects(failed, /could not run/); assert.equal(WorkerClass.instances[1].terminated, true);
  const engineError = runner.run('a', 'b'); WorkerClass.instances[2].send({ ok: false, error: 'Input too large' });
  await assert.rejects(engineError, /Input too large/);
  await assert.rejects(new DiffRunner({ WorkerClass: null }).run('a', 'b'), /Worker support/);
  await assert.rejects(runner.run('a'.repeat(MAX_DIFF_INPUT_BYTES + 1), ''), /2 MiB/);
  assert.equal(runner.pending, null);
});


test('Highlighted text rows retain source line numbers and exact word spans', () => {
  const model = new TextDiffModel('  heading\n- color = red; size = small\n+ color = blue; size = large\n+ extra\n  end');
  const rows = model.range(0, 5);
  assert.deepEqual(rows.map(r => [r.oldLine, r.newLine, r.kind]), [[1,1,'same'],[2,null,'removed'],[null,2,'added'],[null,3,'added'],[3,4,'same']]);
  for (const row of rows.slice(1,3)) assert.equal(row.spans.map(p => p.text).join(''), row.text);
  assert.deepEqual(rows[1].spans.filter(p => p.changed).map(p => p.text), ['red','small']);
  assert.deepEqual(rows[2].spans.filter(p => p.changed).map(p => p.text), ['blue','large']);
  assert.equal(model.summary.firstChangeRow, 1);
  const long = new TextDiffModel('- ' + 'a'.repeat(3999) + '😀z\n+ x');
  assert.equal(long.range(0,1)[0].text, 'a'.repeat(3999));
  assert.equal(long.range(0,1)[0].truncated, true);
  assert.equal(new TextDiffModel('').summary.rows, 0);
});
