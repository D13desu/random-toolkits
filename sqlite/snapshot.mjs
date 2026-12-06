const SIGNATURE = new TextEncoder().encode("SQLite format 3\0");
export const MAX_INPUT = 100 * 1024 * 1024;
export function sqliteHeader(bytes) {
  if (bytes.length < 100 || !SIGNATURE.every((n, i) => bytes[i] === n))
    throw Error("Not an unencrypted SQLite 3 database.");
  const v = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength),
    n = v.getUint16(16),
    pageSize = n === 1 ? 65536 : n;
  if (
    pageSize < 512 ||
    pageSize > 65536 ||
    pageSize & (pageSize - 1) ||
    bytes.length % pageSize
  )
    throw Error("Invalid page size or incomplete database pages.");
  if (![1, 2].includes(bytes[18]) || ![1, 2].includes(bytes[19]))
    throw Error("Unsupported SQLite journal format.");
  return {
    pageSize,
    walMode: bytes[18] === 2 || bytes[19] === 2,
    headerPages: v.getUint32(28),
    userVersion: v.getUint32(60),
    applicationId: v.getUint32(68),
  };
}
function checksum(bytes, start, end, little, state = [0, 0]) {
  const v = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  let [a, b] = state;
  for (let p = start; p < end; p += 8) {
    a = (a + v.getUint32(p, little) + b) >>> 0;
    b = (b + v.getUint32(p + 4, little) + a) >>> 0;
  }
  return [a, b];
}
export function makeSnapshot(database, wal = null) {
  if (database.length + (wal?.length || 0) > MAX_INPUT)
    throw Error("Database and WAL together exceed 100 MiB.");
  const header = sqliteHeader(database),
    warnings = [],
    info = {
      ...header,
      walSupplied: !!wal,
      validFrames: 0,
      committedFrames: 0,
      commitPages: null,
      ignoredTailBytes: 0,
    };
  let snapshot;
  if (wal?.length) {
    if (!header.walMode)
      throw Error(
        "The database header is not in WAL mode. This WAL may be stale or unrelated.",
      );
    if (wal.length < 32) throw Error("Truncated WAL header.");
    const v = new DataView(wal.buffer, wal.byteOffset, wal.byteLength),
      magic = v.getUint32(0);
    if (![0x377f0682, 0x377f0683].includes(magic) || v.getUint32(4) !== 3007000)
      throw Error("Unsupported WAL header or format version.");
    if (v.getUint32(8) !== header.pageSize)
      throw Error("WAL page size does not match the database.");
    const little = magic === 0x377f0682,
      salt1 = v.getUint32(16),
      salt2 = v.getUint32(20);
    let state = checksum(wal, 0, 24, little);
    if (state[0] !== v.getUint32(24) || state[1] !== v.getUint32(28))
      throw Error("WAL header checksum mismatch.");
    const frameSize = 24 + header.pageSize,
      frames = [];
    let p = 32,
      lastCommit = 0,
      commitPages = 0,
      invalid = false;
    for (; p + frameSize <= wal.length; p += frameSize) {
      const page = v.getUint32(p),
        size = v.getUint32(p + 4);
      if (
        !page ||
        page >= 0xfffffffe ||
        v.getUint32(p + 8) !== salt1 ||
        v.getUint32(p + 12) !== salt2
      ) {
        invalid = true;
        break;
      }
      let next = checksum(wal, p, p + 8, little, state);
      next = checksum(wal, p + 24, p + frameSize, little, next);
      if (next[0] !== v.getUint32(p + 16) || next[1] !== v.getUint32(p + 20)) {
        invalid = true;
        break;
      }
      state = next;
      frames.push({ page, offset: p + 24 });
      if (size) {
        lastCommit = frames.length;
        commitPages = size;
      }
    }
    if (invalid && !lastCommit)
      throw Error(
        "WAL frame salt/checksum is invalid before any recoverable commit.",
      );
    info.validFrames = frames.length;
    info.committedFrames = lastCommit;
    info.commitPages = lastCommit ? commitPages : null;
    info.ignoredTailBytes = wal.length - (32 + lastCommit * frameSize);
    if (lastCommit) {
      if (commitPages * header.pageSize > MAX_INPUT)
        throw Error("Recovered database would exceed 100 MiB.");
      snapshot = new Uint8Array(commitPages * header.pageSize);
      snapshot.set(database.subarray(0, snapshot.length));
      for (const frame of frames.slice(0, lastCommit))
        if (frame.page <= commitPages)
          snapshot.set(
            wal.subarray(frame.offset, frame.offset + header.pageSize),
            (frame.page - 1) * header.pageSize,
          );
      sqliteHeader(snapshot);
      const output = new DataView(snapshot.buffer);
      output.setUint32(28, commitPages);
      output.setUint32(92, output.getUint32(24));
    } else
      warnings.push(
        "WAL contains no recoverable committed transaction; using the main database pages.",
      );
    if (info.ignoredTailBytes)
      warnings.push(
        `${info.ignoredTailBytes} WAL bytes after the last valid commit were ignored (uncommitted, incomplete or stale tail).`,
      );
    warnings.push(
      "WAL salts, checksums and page size were checked. These do not prove this WAL belongs to this database; use a matching copy captured together.",
    );
  } else
    warnings.push(
      wal
        ? "The supplied WAL is empty; using the main database pages."
        : "No WAL supplied. If a matching -wal file exists, recent committed changes may be missing.",
    );
  if (!snapshot) snapshot = database.slice();
  // A private standalone memory snapshot has no WAL VFS. Never change evidence.
  snapshot[18] = snapshot[19] = 1;
  info.snapshotBytes = snapshot.length;
  return { bytes: snapshot, info, warnings };
}
