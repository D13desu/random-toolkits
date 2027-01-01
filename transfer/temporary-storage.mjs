import { randomId } from './protocol.mjs?v=5';
import { DiskSink } from './receive-sink.mjs?v=5';

export const TEMP_DIRECTORY = 'd0xd-transfer-tmp-v1';
const OWN_FILE = /^file-[a-f0-9]{32}\.part$/;
const lockName = name => `${TEMP_DIRECTORY}:${name}`;

export function availableQuota(estimate) {
  return Number.isFinite(estimate?.quota) && Number.isFinite(estimate?.usage)
    ? Math.max(0, estimate.quota - estimate.usage) : null;
}
export function checkQuota(size, estimate) {
  const available = availableQuota(estimate);
  if (available !== null && size + 1024 * 1024 > available)
    throw Error(`Not enough browser temporary-storage quota for this file. About ${(available / 1024 ** 3).toFixed(2)} GiB is available. Request persistent browser storage, discard received copies or clear unused temporary files, or use a direct-to-disk receiver.`);
}
async function lease(locks, name) {
  let release;
  const held = new Promise(resolve => { release = resolve; });
  return new Promise((resolve, reject) => {
    locks.request(lockName(name), { mode: 'exclusive', ifAvailable: true }, async lock => {
      if (!lock) { reject(Error('This temporary file is in use by another tab.')); return; }
      resolve(release);
      await held;
    }).catch(reject);
  });
}

// Deletes only recognizable files in our own OPFS directory, and only when a
// Web Lock proves no active transfer/download in another tab owns the file.
export async function cleanupTemporaryFiles(storage = navigator.storage, locks = navigator.locks) {
  if (!storage?.getDirectory || !locks?.request) return { removed: 0, busy: 0 };
  let directory;
  try { directory = await (await storage.getDirectory()).getDirectoryHandle(TEMP_DIRECTORY); }
  catch (error) { if (error.name === 'NotFoundError') return { removed: 0, busy: 0 }; throw error; }
  let removed = 0, busy = 0, scanned = 0;
  for await (const [name, handle] of directory.entries()) {
    if (++scanned > 128) break;
    if (handle.kind !== 'file' || !OWN_FILE.test(name)) continue;
    await locks.request(lockName(name), { mode: 'exclusive', ifAvailable: true }, async lock => {
      if (!lock) { busy++; return; }
      try { await directory.removeEntry(name); removed++; }
      catch (error) { if (error.name !== 'NotFoundError') throw error; }
    });
  }
  return { removed, busy };
}

export async function createTemporarySink(size, storage = navigator.storage, locks = navigator.locks) {
  if (!storage?.getDirectory || !locks?.request) throw Error('Browser temporary-file storage is unavailable. Use the 100 MiB memory fallback or a supported browser.');
  if (storage.estimate) checkQuota(size, await storage.estimate());
  const directory = await (await storage.getDirectory()).getDirectoryHandle(TEMP_DIRECTORY, { create: true });
  const name = `file-${randomId()}.part`;
  const release = await lease(locks, name);
  let created = false, disposed = false, disposal;
  const dispose = () => {
    if (disposed) return Promise.resolve();
    if (disposal) return disposal;
    disposal = (async () => {
      try {
        if (created) {
          try { await directory.removeEntry(name); }
          catch (error) { if (error.name !== 'NotFoundError') throw error; }
        }
        disposed = true;
      } finally { release(); }
    })().finally(() => { disposal = undefined; });
    return disposal;
  };
  try {
    try { await directory.getFileHandle(name); throw Error('Temporary file collision; retry the transfer.'); }
    catch (error) { if (error.name !== 'NotFoundError') throw error; }
    const handle = await directory.getFileHandle(name, { create: true });
    created = true;
    if (typeof handle.createWritable !== 'function') throw Error('This browser cannot write temporary files incrementally. Use the memory fallback or update the browser.');
    const stream = await handle.createWritable({ keepExistingData: false });
    return new TemporarySink(stream, handle, dispose, size);
  } catch (error) {
    try { await dispose(); }
    catch { throw Error(`${error.message} Temporary-file cleanup could not be confirmed.`); }
    throw error;
  }
}

class TemporarySink extends DiskSink {
  constructor(stream, handle, dispose, size) {
    super(stream);
    this.kind = 'temporary';
    this.handle = handle;
    this.dispose = dispose;
    this.size = size;
  }
  async finish() {
    await super.finish();
    const file = await this.handle.getFile();
    if (file.size !== this.size) throw Error('Temporary file length does not match the declared size.');
    // getFile() returns a file-backed Blob; never read it into an ArrayBuffer.
    return { blob: file, temporary: true, saved: false, dispose: this.dispose };
  }
  async abort() {
    try { await super.abort(); }
    finally { await this.dispose(); }
  }
}
