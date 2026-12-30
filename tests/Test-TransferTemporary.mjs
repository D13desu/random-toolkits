import { test } from 'node:test';
import assert from 'node:assert/strict';
import { availableQuota, checkQuota, cleanupTemporaryFiles, createTemporarySink, TEMP_DIRECTORY } from '../transfer/temporary-storage.mjs';

const missing = () => Object.assign(Error('Missing'), { name: 'NotFoundError' });
function fixture() {
  const files = new Map(), held = new Set();
  let directoryCreated = false;
  const locks = { request: async (name, options, callback) => {
    if (held.has(name)) return callback(null);
    held.add(name);
    try { return await callback({ name }); } finally { held.delete(name); }
  } };
  const directory = {
    async getFileHandle(name, options) {
      if (!files.has(name)) {
        if (!options?.create) throw missing();
        files.set(name, { blob: new Blob([]), kind: 'file' });
      }
      const file = files.get(name);
      return {
        getFile: async () => file.blob,
        createWritable: async () => {
          const parts = [];
          return { write: async data => parts.push(data), close: async () => { file.blob = new Blob(parts); }, abort: async () => { parts.length = 0; } };
        }
      };
    },
    async removeEntry(name) { if (!files.delete(name)) throw missing(); },
    async *entries() { for (const [name, file] of files) yield [name, file]; }
  };
  const root = { getDirectoryHandle: async (name, options) => {
    assert.equal(name, TEMP_DIRECTORY);
    if (!directoryCreated && !options?.create) throw missing();
    directoryCreated = true;
    return directory;
  } };
  const storage = { getDirectory: async () => root, estimate: async () => ({ quota: 4 * 1024 ** 3, usage: 0 }) };
  return { files, held, locks, storage, directory };
}
test('quota preflight rejects insufficient space before creating files; unknown quota remains unknown', async () => {
  assert.equal(availableQuota({ quota: 100, usage: 20 }), 80);
  assert.equal(availableQuota({ quota: 100, usage: 200 }), 0);
  assert.equal(availableQuota({}), null);
  assert.doesNotThrow(() => checkQuota(5 * 1024 ** 4, {}));
  const f = fixture();
  f.storage.estimate = async () => ({ quota: 1024 ** 3, usage: 0 });
  await assert.rejects(() => createTemporarySink(2 * 1024 ** 3, f.storage, f.locks), /quota/);
  assert.equal(f.files.size, 0);
  assert.equal(f.held.size, 0);
});
test('temporary sink produces a file-backed result and retains its lock until discarded', async () => {
  const f = fixture(), sink = await createTemporarySink(3, f.storage, f.locks);
  await sink.write(new Uint8Array([1, 2, 3]).buffer);
  const result = await sink.finish();
  assert.equal(result.temporary, true);
  assert.equal(result.saved, false);
  assert.equal(result.blob.size, 3);
  assert.deepEqual(new Uint8Array(await result.blob.arrayBuffer()), new Uint8Array([1, 2, 3]));
  assert.equal(f.held.size, 1);
  assert.deepEqual(await cleanupTemporaryFiles(f.storage, f.locks), { removed: 0, busy: 1 });
  await result.dispose();
  await result.dispose();
  assert.equal(f.files.size, 0);
  await Promise.resolve();
  assert.equal(f.held.size, 0);
});
test('cleanup removes recognizable abandoned files and protects active/foreign files', async () => {
  const f = fixture(), sink = await createTemporarySink(0, f.storage, f.locks);
  f.files.set(`file-${'a'.repeat(32)}.part`, { kind: 'file', blob: new Blob([]) });
  f.files.set('unrelated.txt', { kind: 'file' });
  f.files.set(`file-${'b'.repeat(32)}.part`, { kind: 'directory' });
  assert.deepEqual(await cleanupTemporaryFiles(f.storage, f.locks), { removed: 1, busy: 1 });
  assert.ok(f.files.has('unrelated.txt'));
  assert.ok(f.files.has(`file-${'b'.repeat(32)}.part`));
  await sink.abort();
  assert.equal(f.files.size, 2);
});
test('cancellation removes its temporary file and allows later cleanup', async () => {
  const f = fixture(), sink = await createTemporarySink(1, f.storage, f.locks);
  await sink.write(new Uint8Array([1]).buffer);
  await sink.abort();
  assert.equal(f.files.size, 0);
  await assert.rejects(() => sink.finish(), /cancelled/);
  assert.deepEqual(await cleanupTemporaryFiles(f.storage, f.locks), { removed: 0, busy: 0 });
});
test('permission/write-API failures release leases and remove only the newly created file', async () => {
  const f = fixture();
  f.directory.getFileHandle = async (name, options) => {
    if (!options?.create) throw missing();
    f.files.set(name, { kind: 'file' });
    return {};
  };
  await assert.rejects(() => createTemporarySink(0, f.storage, f.locks), /incrementally/);
  assert.equal(f.files.size, 0);
  await Promise.resolve();
  assert.equal(f.held.size, 0);
  assert.deepEqual(await cleanupTemporaryFiles({}, {}), { removed: 0, busy: 0 });
});
test('temporary sink verifies the final file length before reporting success', async () => {
  const f = fixture(), sink = await createTemporarySink(5, f.storage, f.locks);
  await sink.write(new Uint8Array([1]).buffer);
  await assert.rejects(() => sink.finish(), /length/);
  await sink.abort();
  assert.equal(f.files.size, 0);
});
test('runtime quota failures allow the incomplete file and its lease to be cleaned', async () => {
  const f = fixture(), original = f.directory.getFileHandle;
  f.directory.getFileHandle = async (...args) => {
    const handle = await original(...args);
    handle.createWritable = async () => ({ write: async () => { throw Object.assign(Error('Quota exhausted'), { name: 'QuotaExceededError' }); }, abort: async () => {} });
    return handle;
  };
  const sink = await createTemporarySink(1, f.storage, f.locks);
  await sink.write(new Uint8Array([1]).buffer);
  await assert.rejects(() => sink.finish(), /Quota exhausted/);
  await sink.abort();
  assert.equal(f.files.size, 0);
  await Promise.resolve();
  assert.equal(f.held.size, 0);
});
test('failed deletion remains visible and can be retried without holding a stale lock', async () => {
  const f = fixture(), sink = await createTemporarySink(0, f.storage, f.locks), result = await sink.finish();
  const remove = f.directory.removeEntry;
  f.directory.removeEntry = async () => { throw Error('Deletion denied'); };
  await assert.rejects(() => result.dispose(), /Deletion denied/);
  assert.equal(f.files.size, 1);
  await Promise.resolve();
  assert.equal(f.held.size, 0);
  f.directory.removeEntry = remove;
  await result.dispose();
  assert.equal(f.files.size, 0);
});
