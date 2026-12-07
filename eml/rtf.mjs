const seed =
  "{\\rtf1\\ansi\\mac\\deff0\\deftab720{\\fonttbl;}{\\f0\\fnil \\froman \\fswiss \\fmodern \\fscript \\fdecor MS Sans SerifSymbolArialTimes New RomanCourier{\\colortbl\\red0\\green0\\blue0\n\r\\par \\pard\\plain\\f0\\fs20\\b\\i\\u\\tab\\tx";
export function decompressRTF(bytes) {
  if (bytes.length < 16) throw Error("Compressed RTF header is truncated.");
  const v = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength),
    compressed = v.getUint32(0, true),
    raw = v.getUint32(4, true),
    magic = v.getUint32(8, true);
  if (compressed + 4 !== bytes.length || raw > 4 * 1024 * 1024)
    throw Error("RTF size mismatch or 4 MiB output limit exceeded.");
  if (magic === 0x414c454d) {
    if (bytes.length - 16 < raw)
      throw Error("Uncompressed RTF body is truncated.");
    return bytes.slice(16, 16 + raw);
  }
  if (magic !== 0x75465a4c)
    throw Error("Unsupported RTF compression signature.");
  let crc = 0;
  for (const value of bytes.subarray(16)) {
    crc ^= value;
    for (let i = 0; i < 8; i++)
      crc = crc & 1 ? 0xedb88320 ^ (crc >>> 1) : crc >>> 1;
  }
  if (crc >>> 0 !== v.getUint32(12, true))
    throw Error("Compressed RTF CRC mismatch.");
  const dict = new Uint8Array(4096);
  dict.set(new TextEncoder().encode(seed));
  let pos = seed.length,
    p = 16,
    n = 0;
  const out = new Uint8Array(raw);
  const put = (value) => {
    if (n >= raw) throw Error("RTF expansion exceeds declared size.");
    out[n++] = value;
    dict[pos] = value;
    pos = (pos + 1) & 4095;
  };
  while (p < bytes.length && n < raw) {
    const flags = bytes[p++];
    for (let bit = 0; bit < 8 && n < raw; bit++) {
      if (flags & (1 << bit)) {
        if (p + 2 > bytes.length) throw Error("Truncated RTF reference.");
        const a = bytes[p++],
          b = bytes[p++],
          offset = (a << 4) | (b >> 4),
          length = (b & 15) + 2;
        if (offset === pos) {
          if (n !== raw) throw Error("RTF ended before its declared size.");
          return out;
        }
        for (let i = 0; i < length; i++) put(dict[(offset + i) & 4095]);
      } else {
        if (p >= bytes.length) throw Error("Truncated RTF literal.");
        put(bytes[p++]);
      }
    }
  }
  if (n !== raw) throw Error("RTF output size mismatch.");
  return out;
}
export function rtfText(bytes) {
  let source = "";
  for (let i = 0; i < bytes.length; i += 16384)
    source += String.fromCharCode(...bytes.subarray(i, i + 16384));
  if (!/^\s*\{\\rtf\d/.test(source)) throw Error("RTF header is missing.");
  let output = "",
    state = { skip: false, uc: 1 },
    stack = [],
    skipChars = 0,
    hex = [];
  const decoder = new TextDecoder("windows-1252");
  const emit = (s) => {
      if (!state.skip) output += s;
    },
    flush = () => {
      if (hex.length) {
        emit(decoder.decode(Uint8Array.from(hex)));
        hex = [];
      }
    };
  const destinations = new Set([
    "fonttbl",
    "colortbl",
    "stylesheet",
    "info",
    "pict",
    "object",
    "datastore",
    "xmlnstbl",
    "header",
    "footer",
    "filetbl",
    "listtable",
    "listoverridetable",
    "themedata",
    "colorschememapping",
  ]);
  for (let p = 0; p < source.length; ) {
    const c = source[p++];
    if (c === "\\" && source[p] === "'") {
      const value = source.slice(p + 1, p + 3);
      if (!/^[a-f\d]{2}$/i.test(value))
        throw Error("Malformed RTF hex escape.");
      if (skipChars) skipChars--;
      else hex.push(parseInt(value, 16));
      p += 3;
      continue;
    }
    flush();
    if (c === "{") {
      if (stack.length >= 128) throw Error("RTF nesting exceeds 128 groups.");
      stack.push({ ...state });
      continue;
    }
    if (c === "}") {
      if (!stack.length) throw Error("Unbalanced RTF groups.");
      state = stack.pop();
      continue;
    }
    if (c !== "\\") {
      if (!/[\r\n]/.test(c)) {
        if (skipChars) skipChars--;
        else emit(c);
      }
      continue;
    }
    if (p >= source.length) throw Error("Truncated RTF escape.");
    const next = source[p];
    if (["\\", "{", "}"].includes(next)) {
      p++;
      if (skipChars) skipChars--;
      else emit(next);
      continue;
    }
    if (next === "*") {
      state.skip = true;
      p++;
      continue;
    }
    if (!/[a-z]/i.test(next)) {
      p++;
      if (skipChars) skipChars--;
      else if (next === "~") emit(" ");
      else if (next === "_") emit("‑");
      continue;
    }
    const match = /^([a-z]+)(-?\d+)? ?/i.exec(source.slice(p, p + 80));
    p += match[0].length;
    const word = match[1].toLowerCase(),
      n = match[2] === undefined ? null : Number(match[2]);
    if (destinations.has(word)) state.skip = true;
    if (word === "bin") {
      if (n === null || n < 0 || p + n > source.length)
        throw Error("RTF binary data exceeds its bounds.");
      p += n;
      continue;
    }
    if (word === "uc") {
      state.uc = Math.max(0, Math.min(16, n ?? 1));
      continue;
    }
    if (word === "u" && n !== null) {
      emit(String.fromCharCode(n < 0 ? n + 65536 : n));
      skipChars = state.uc;
      continue;
    }
    if (["par", "line"].includes(word)) emit("\n");
    else if (word === "tab") emit("\t");
    else if (word === "emdash") emit("—");
    else if (word === "endash") emit("–");
    else if (word === "bullet") emit("•");
  }
  flush();
  if (stack.length) throw Error("Unbalanced RTF groups.");
  return {
    source,
    text: output.replace(/\n{3,}/g, "\n\n").trim(),
    note: "RTF text is a bounded best-effort interpretation; formatting, objects and HTML encapsulation are not rendered. ANSI hex escapes use Windows-1252; Unicode controls are preserved.",
  };
}
