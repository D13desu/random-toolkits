// Minimal synthetic Outlook property containers; no client or third-party data.
const E = 0xfffffffe,
  F = 0xffffffff,
  enc = new TextEncoder();
const utf16 = (s) => {
  const b = new Uint8Array(s.length * 2),
    v = new DataView(b.buffer);
  for (let i = 0; i < s.length; i++) v.setUint16(i * 2, s.charCodeAt(i), true);
  return b;
};
const node = (name, children) => ({ name, children });
function props(values, header = 32) {
  const fixed = new Uint8Array(header + values.length * 16),
    v = new DataView(fixed.buffer),
    children = [];
  values.forEach(([id, type, value], i) => {
    const p = header + i * 16;
    v.setUint32(p, (id << 16) | type, true);
    if (type === 3) v.setUint32(p + 8, value, true);
    else if (type === 64) v.setBigUint64(p + 8, value, true);
    else {
      const data = typeof value === "string" ? utf16(value + "\0") : value;
      v.setUint32(p + 8, data.length, true);
      children.push({
        name: `__substg1.0_${id.toString(16).padStart(4, "0")}${type.toString(16).padStart(4, "0")}`,
        data,
      });
    }
  });
  return [{ name: "__properties_version1.0", data: fixed }, ...children];
}
export function literalRtf(source) {
  const data = enc.encode(source),
    chunks = [];
  for (let i = 0; i < data.length; i += 8)
    chunks.push(0, ...data.subarray(i, i + 8));
  const b = new Uint8Array(16 + chunks.length),
    v = new DataView(b.buffer);
  v.setUint32(0, b.length - 4, true);
  v.setUint32(4, data.length, true);
  v.setUint32(8, 0x75465a4c, true);
  b.set(chunks, 16);
  let crc = 0;
  for (const byte of chunks) {
    crc ^= byte;
    for (let i = 0; i < 8; i++)
      crc = crc & 1 ? 0xedb88320 ^ (crc >>> 1) : crc >>> 1;
  }
  v.setUint32(12, crc >>> 0, true);
  return b;
}
export const attachmentBytes = new Uint8Array([0, 1, 2, 127, 128, 255]);
export const nestedEml = enc.encode(
  "From: Original <original@origin.invalid>\r\nTo: Reader <reader@recipient.invalid>\r\nSubject: Separate attached original\r\nAuthentication-Results: mx.origin.invalid; spf=fail smtp.mailfrom=original@origin.invalid\r\n\r\nThis message has its own headers.",
);
function messageNode(
  name,
  { embedded = false, headers = false, nested = true } = {},
) {
  const values = [
    [
      0x0037,
      31,
      embedded ? "Embedded Outlook message" : "Synthetic MSG example",
    ],
    [0x001a, 31, "IPM.Note"],
    [0x0c1a, 31, "Pоrtаl"],
    [0x0c1e, 31, "SMTP"],
    [0x0c1f, 31, embedded ? "inner@inner.invalid" : "sender@unrelated.invalid"],
    [0x5d01, 31, embedded ? "inner@inner.invalid" : "sender@unrelated.invalid"],
    [0x1000, 31, "Plain message body"],
    [
      0x1013,
      258,
      enc.encode(
        '<p>HTML body</p><a href="https://target.invalid/path">https://www.brand.invalid/</a><script>fetch("https://never.invalid")</script>',
      ),
    ],
    [
      0x1009,
      258,
      literalRtf(
        "{\\rtf1\\ansi RTF body\\par Unicode \\u8364? and \\" + "'e9}",
      ),
    ],
    [0x0039, 64, 134411940000000000n],
    [0x0e06, 64, 134411940010000000n],
    [0x0e07, 3, 1],
    [0x0017, 3, 1],
  ];
  if (headers)
    values.push([
      0x007d,
      31,
      "From: Header Sender <preserved@headers.invalid>\r\nTo: Target <target@recipient.invalid>\r\nSubject: Preserved header subject\r\nAuthentication-Results: mx.headers.invalid; spf=pass smtp.mailfrom=preserved@headers.invalid\r\nContent-Type: multipart/mixed; boundary=not-present-in-msg-properties\r\n",
    ]);
  const children = props(values, embedded ? 24 : 32);
  children.push(
    node(
      "__recip_version1.0_#00000000",
      props(
        [
          [0x3001, 31, "Reader"],
          [0x3002, 31, "SMTP"],
          [0x3003, 31, "reader@recipient.invalid"],
          [0x0c15, 3, 1],
        ],
        8,
      ),
    ),
  );
  if (nested) {
    children.push(
      node(
        "__attach_version1.0_#00000000",
        props(
          [
            [0x3705, 3, 1],
            [0x3707, 31, "sample.bin"],
            [0x370e, 31, "application/octet-stream"],
            [0x3701, 258, attachmentBytes],
          ],
          8,
        ),
      ),
    );
    children.push(
      node(
        "__attach_version1.0_#00000001",
        props(
          [
            [0x3705, 3, 1],
            [0x3707, 31, "original.eml"],
            [0x370e, 31, "message/rfc822"],
            [0x3701, 258, nestedEml],
          ],
          8,
        ),
      ),
    );
    const child = messageNode("__substg1.0_3701000d", {
      embedded: true,
      nested: false,
    });
    children.push(
      node("__attach_version1.0_#00000002", [
        ...props(
          [
            [0x3705, 3, 5],
            [0x3707, 31, "embedded.msg"],
          ],
          8,
        ),
        child,
      ]),
    );
  }
  return node(name, children);
}
export function compoundFixture(root) {
  const entries = [];
  function add(n) {
    n.id = entries.length;
    entries.push(n);
    for (const child of n.children || []) add(child);
  }
  add(root);
  const sectors = [],
    fat = [],
    mini = [],
    miniChunks = [];
  const alloc = (data) => {
    const count = Math.ceil(data.length / 512),
      start = sectors.length;
    for (let i = 0; i < count; i++) {
      const out = new Uint8Array(512);
      out.set(data.subarray(i * 512, i * 512 + 512));
      sectors.push(out);
      fat.push(i + 1 < count ? start + i + 1 : E);
    }
    return count ? start : E;
  };
  for (const n of entries)
    if (n.data) {
      n.size = n.data.length;
      if (n.size >= 4096) n.start = alloc(n.data);
      else if (n.size) {
        n.start = mini.length;
        const count = Math.ceil(n.size / 64);
        for (let i = 0; i < count; i++) {
          const out = new Uint8Array(64);
          out.set(n.data.subarray(i * 64, i * 64 + 64));
          miniChunks.push(out);
          mini.push(i + 1 < count ? mini.length + 1 : E);
        }
      } else n.start = E;
    }
  const miniStream = new Uint8Array(miniChunks.length * 64);
  miniChunks.forEach((c, i) => miniStream.set(c, i * 64));
  root.start = alloc(miniStream);
  root.size = miniStream.length;
  const mf = new Uint8Array(Math.ceil((mini.length * 4) / 512) * 512);
  mf.fill(255);
  const m = new DataView(mf.buffer);
  mini.forEach((n, i) => m.setUint32(i * 4, n, true));
  const mfStart = alloc(mf);
  const dir = new Uint8Array(Math.ceil((entries.length * 128) / 512) * 512);
  entries.forEach((n) => {
    const p = n.id * 128,
      v = new DataView(dir.buffer, p, 128),
      name = utf16(n.name + "\0");
    dir.set(name, p);
    v.setUint16(64, name.length, true);
    dir[p + 66] = n === root ? 5 : n.children ? 1 : 2;
    dir[p + 67] = 1;
    v.setUint32(68, F, true);
    v.setUint32(72, F, true);
    v.setUint32(76, n.children?.[0]?.id ?? F, true);
    v.setUint32(116, n.start ?? E, true);
    v.setBigUint64(120, BigInt(n.size || 0), true);
  });
  for (const n of entries)
    if (n.children)
      for (let i = 0; i < n.children.length - 1; i++)
        new DataView(dir.buffer).setUint32(
          n.children[i].id * 128 + 72,
          n.children[i + 1].id,
          true,
        );
  const dirStart = alloc(dir),
    fatID = sectors.length;
  if (fatID >= 128) throw Error("Synthetic builder supports one FAT sector.");
  fat.push(0xfffffffd);
  const ft = new Uint8Array(512);
  ft.fill(255);
  fat.forEach((n, i) => new DataView(ft.buffer).setUint32(i * 4, n, true));
  sectors.push(ft);
  const header = new Uint8Array(512),
    h = new DataView(header.buffer);
  header.set([208, 207, 17, 224, 161, 177, 26, 225]);
  h.setUint16(24, 62, true);
  h.setUint16(26, 3, true);
  h.setUint16(28, 0xfffe, true);
  h.setUint16(30, 9, true);
  h.setUint16(32, 6, true);
  h.setUint32(44, 1, true);
  h.setUint32(48, dirStart, true);
  h.setUint32(56, 4096, true);
  h.setUint32(60, mfStart, true);
  h.setUint32(64, mf.length / 512, true);
  h.setUint32(68, E, true);
  header.fill(255, 76);
  h.setUint32(76, fatID, true);
  const out = new Uint8Array(512 * (sectors.length + 1));
  out.set(header);
  sectors.forEach((s, i) => out.set(s, (i + 1) * 512));
  return out;
}
export const makeMsg = (options = {}) =>
  compoundFixture(messageNode("Root Entry", options));
