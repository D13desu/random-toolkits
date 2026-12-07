// Bounded, read-only Compound File Binary reader (MS-CFB v3/v4).
const FREE = 0xffffffff,
  END = 0xfffffffe,
  FAT = 0xfffffffd,
  DIF = 0xfffffffc;
export function openCompoundFile(bytes) {
  const b = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes),
    v = new DataView(b.buffer, b.byteOffset, b.byteLength);
  const need = (o, n) => {
    if (o < 0 || o + n > b.length)
      throw Error("Compound-file structure is out of bounds.");
  };
  need(0, 512);
  if (![208, 207, 17, 224, 161, 177, 26, 225].every((n, i) => b[i] === n))
    throw Error("Not a Compound File Binary document.");
  const u16 = (o) => (need(o, 2), v.getUint16(o, true)),
    u32 = (o) => (need(o, 4), v.getUint32(o, true)),
    major = u16(26),
    shift = u16(30);
  if (
    u16(28) !== 0xfffe ||
    ![3, 4].includes(major) ||
    shift !== (major === 3 ? 9 : 12) ||
    u16(32) !== 6 ||
    u32(56) !== 4096
  )
    throw Error(
      "Unsupported compound-file header, sector size or mini-stream cutoff.",
    );
  const size = 2 ** shift,
    sectors = b.length / size - 1;
  if (!Number.isInteger(sectors) || sectors < 1)
    throw Error("Incomplete compound-file sectors.");
  const sector = (id) => {
    if (!Number.isInteger(id) || id < 0 || id >= sectors)
      throw Error("Compound-file sector ID is out of range.");
    return b.subarray((id + 1) * size, (id + 2) * size);
  };
  const fatCount = u32(44),
    difCount = u32(72);
  if (!fatCount || fatCount > sectors || difCount > sectors)
    throw Error("Invalid FAT/DIFAT sector count.");
  const fatIDs = [],
    difIDs = new Set();
  for (let i = 0; i < 109; i++) {
    const id = u32(76 + i * 4);
    if (id !== FREE) fatIDs.push(id);
  }
  let next = u32(68);
  for (let n = 0; n < difCount; n++) {
    if (difIDs.has(next)) throw Error("Cyclic DIFAT chain.");
    difIDs.add(next);
    const data = sector(next),
      d = new DataView(data.buffer, data.byteOffset, data.byteLength);
    for (let p = 0; p < size - 4; p += 4) {
      const id = d.getUint32(p, true);
      if (id !== FREE) fatIDs.push(id);
    }
    next = d.getUint32(size - 4, true);
  }
  if (
    (difCount && next !== END) ||
    fatIDs.length !== fatCount ||
    new Set(fatIDs).size !== fatIDs.length
  )
    throw Error("Inconsistent compound-file FAT/DIFAT.");
  const fat = new Uint32Array(fatCount * (size / 4));
  for (let i = 0; i < fatIDs.length; i++) {
    const data = sector(fatIDs[i]),
      d = new DataView(data.buffer, data.byteOffset, data.byteLength);
    for (let j = 0; j < size / 4; j++)
      fat[(i * size) / 4 + j] = d.getUint32(j * 4, true);
  }
  if (
    fat.length < sectors ||
    fatIDs.some((id) => fat[id] !== FAT) ||
    [...difIDs].some((id) => fat[id] !== DIF)
  )
    throw Error("Invalid FAT sector markers.");
  let work = 0;
  function regular(start, length = null) {
    const chunks = [],
      seen = new Set();
    let id = start,
      total = 0;
    while (id !== END) {
      if (seen.has(id) || seen.size >= sectors)
        throw Error("Cyclic or excessive FAT chain.");
      seen.add(id);
      const data = sector(id);
      chunks.push(data);
      total += size;
      if (total > 100 * 1024 * 1024)
        throw Error("Compound-file stream exceeds the read budget.");
      id = fat[id];
      if (length !== null && total >= length) {
        if (id !== END)
          throw Error("Compound stream has an inconsistent allocation length.");
        break;
      }
    }
    if (length !== null && total < length)
      throw Error("Truncated compound-file stream.");
    const n = length ?? total;
    work += n;
    if (work > 100 * 1024 * 1024)
      throw Error("Compound-file decoded stream budget exceeds 100 MiB.");
    const out = new Uint8Array(n);
    let p = 0;
    for (const chunk of chunks) {
      const end = Math.min(chunk.length, n - p);
      if (end > 0) out.set(chunk.subarray(0, end), p);
      p += end;
    }
    return out;
  }
  const rawDir = regular(u32(48));
  if (rawDir.length / 128 > 10000)
    throw Error("Compound directory exceeds 10,000 entries.");
  const dirs = [],
    decoder = new TextDecoder("utf-16le", { fatal: true });
  for (let p = 0; p < rawDir.length; p += 128) {
    const d = new DataView(rawDir.buffer, p, 128),
      type = rawDir[p + 66];
    if (type === 0) {
      dirs.push(null);
      continue;
    }
    if (![1, 2, 5].includes(type))
      throw Error("Invalid compound directory entry type.");
    const n = d.getUint16(64, true);
    if (n < 2 || n > 64 || n % 2 || d.getUint16(n - 2, true) !== 0)
      throw Error("Invalid compound directory name.");
    const length = d.getBigUint64(120, true);
    if (length > 25n * 1024n * 1024n)
      throw Error("Compound stream exceeds 25 MiB.");
    dirs.push({
      id: p / 128,
      name: decoder.decode(rawDir.subarray(p, p + n - 2)),
      type,
      left: d.getUint32(68, true),
      right: d.getUint32(72, true),
      child: d.getUint32(76, true),
      start: d.getUint32(116, true),
      size: Number(length),
      children: new Map(),
    });
  }
  const root = dirs[0];
  if (!root || root.type !== 5)
    throw Error("Compound root storage is missing.");
  const owned = new Set([0]);
  function populate(parent, depth) {
    if (depth > 32) throw Error("Compound storage nesting exceeds 32 levels.");
    const stack = [parent.child];
    while (stack.length) {
      const id = stack.pop();
      if (id === FREE) continue;
      const entry = dirs[id];
      if (!entry || owned.has(id))
        throw Error("Invalid or cyclic compound directory tree.");
      owned.add(id);
      const key = entry.name.toLowerCase();
      if (parent.children.has(key))
        throw Error("Duplicate compound stream/storage name.");
      parent.children.set(key, entry);
      stack.push(entry.left, entry.right);
      if (entry.type === 1) populate(entry, depth + 1);
    }
  }
  populate(root, 0);
  const miniCount = u32(64),
    miniRaw = miniCount ? regular(u32(60), miniCount * size) : new Uint8Array(),
    mini = new Uint32Array(miniRaw.length / 4);
  for (let i = 0; i < mini.length; i++)
    mini[i] = new DataView(miniRaw.buffer).getUint32(i * 4, true);
  let miniStream = null;
  const cache = new Map();
  function read(entry) {
    if (!entry || entry.type !== 2) throw Error("Compound stream is missing.");
    if (cache.has(entry.id)) return cache.get(entry.id);
    let out;
    if (!entry.size) out = new Uint8Array();
    else if (entry.size >= 4096) out = regular(entry.start, entry.size);
    else {
      if (!miniStream)
        miniStream = root.size
          ? regular(root.start, root.size)
          : new Uint8Array();
      out = new Uint8Array(entry.size);
      let id = entry.start,
        p = 0;
      const seen = new Set();
      while (p < out.length) {
        if (
          id >= mini.length ||
          seen.has(id) ||
          id * 64 + 64 > miniStream.length
        )
          throw Error("Invalid or cyclic mini-stream chain.");
        seen.add(id);
        const n = Math.min(64, out.length - p);
        out.set(miniStream.subarray(id * 64, id * 64 + n), p);
        p += n;
        id = mini[id];
      }
      if (id !== END)
        throw Error("Mini-stream allocation length is inconsistent.");
      work += out.length;
      if (work > 100 * 1024 * 1024)
        throw Error("Compound-file read budget exceeds 100 MiB.");
    }
    cache.set(entry.id, out);
    return out;
  }
  return { root, read, major, sectorSize: size };
}
