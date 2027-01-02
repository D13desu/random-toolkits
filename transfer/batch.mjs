import { MAX_BATCH_FILES, parseControl, randomId, safeName } from './protocol.mjs?v=6';
import { DiskSink } from './receive-sink.mjs?v=6';

export function batchOffer(files) {
  if (!files || files.length < 2 || files.length > MAX_BATCH_FILES) throw Error(`Choose between 2 and ${MAX_BATCH_FILES} files per batch.`);
  const names = new Set();
  const items = Array.from(files, file => {
    if (!file || typeof file.name !== 'string' || file.name.length > 255) throw Error('Invalid file name.');
    const original = safeName(file.name);
    let name = original, number = 1;
    while (names.has(name.normalize('NFC').toUpperCase())) {
      const suffix = ` (${++number})`, dot = original.lastIndexOf('.');
      const extension = dot > 0 ? original.slice(dot).slice(-30) : '';
      name = original.slice(0, Math.min(dot > 0 ? dot : original.length, 200 - suffix.length - extension.length)) + suffix + extension;
    }
    names.add(name.normalize('NFC').toUpperCase());
    return { id: randomId(), name, size: file.size };
  });
  return parseControl(JSON.stringify({ kind: 'batch', id: randomId(), items }));
}

// Approval selects the parent once. New batch directories isolate the transfer
// from existing files; create one native writable lazily per accepted manifest item.
export async function directoryBatch(parent) {
  const name = `d0xd-transfer-${new Date().toISOString().replace(/[:.]/g, '-')}-${randomId()}`;
  try { await parent.getDirectoryHandle(name); throw Error('Batch directory already exists. Retry.'); }
  catch (error) { if (error.name !== 'NotFoundError') throw error; }
  const directory = await parent.getDirectoryHandle(name, { create: true });
  return { name, createSink: async item => {
    if (item.name !== safeName(item.name)) throw Error('Unsafe destination name.');
    try { await directory.getFileHandle(item.name); throw Error('Destination already exists; refusing to replace it.'); }
    catch (error) { if (error.name !== 'NotFoundError') throw error; }
    const handle = await directory.getFileHandle(item.name, { create: true });
    return new DiskSink(await handle.createWritable({ keepExistingData: false }));
  } };
}
