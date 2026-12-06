import { deflateSync } from "node:zlib";
const enc = new TextEncoder();
const join = (...arrays) => {
  const b = new Uint8Array(arrays.reduce((n, a) => n + a.length, 0));
  let p = 0;
  for (const a of arrays) {
    b.set(a, p);
    p += a.length;
  }
  return b;
};
const wide = (text) => {
  const b = new Uint8Array(text.length * 2),
    v = new DataView(b.buffer);
  for (let i = 0; i < text.length; i++)
    v.setUint16(i * 2, text.charCodeAt(i), true);
  return b;
};
export function lnkSample({ unicode = true, network = false } = {}) {
  const header = new Uint8Array(76),
    h = new DataView(header.buffer);
  h.setUint32(0, 76, true);
  header.set([1, 20, 2, 0, 0, 0, 0, 0, 192, 0, 0, 0, 0, 0, 0, 70], 4);
  h.setUint32(
    20,
    2 | 4 | 8 | 16 | 32 | 64 | (unicode ? 128 : 0) | (2 ** 25),
    true,
  );
  h.setUint32(52, 12345, true);
  h.setUint32(60, 1, true);
  h.setBigUint64(
    28,
    BigInt(Date.parse("2026-01-02T03:04:05Z") + 11644473600000) * 10000n,
    true,
  );
  let info;
  if (network) {
    const share = enc.encode("\\\\server.example.invalid\\share\0"),
      suffix = enc.encode("sample.exe\0"),
      net = new Uint8Array(20 + share.length),
      n = new DataView(net.buffer);
    n.setUint32(0, net.length, true);
    n.setUint32(8, 20, true);
    net.set(share, 20);
    info = new Uint8Array(28 + net.length + suffix.length);
    const v = new DataView(info.buffer);
    v.setUint32(0, info.length, true);
    v.setUint32(4, 28, true);
    v.setUint32(8, 2, true);
    v.setUint32(20, 28, true);
    v.setUint32(24, 28 + net.length, true);
    info.set(net, 28);
    info.set(suffix, 28 + net.length);
  } else {
    const volume = join(new Uint8Array(16), enc.encode("Disk\0")),
      vol = new DataView(volume.buffer);
    vol.setUint32(0, volume.length, true);
    vol.setUint32(4, 3, true);
    vol.setUint32(8, 0x1234abcd, true);
    vol.setUint32(12, 16, true);
    const base = enc.encode("C:\\Tools\\sample.exe\0"),
      suffix = enc.encode("sample.exe\0"),
      uw = wide("C:\\Tools\\café.exe\0"),
      sw = wide("café.exe\0");
    info = join(new Uint8Array(36), volume, base, suffix, uw, sw);
    const v = new DataView(info.buffer);
    v.setUint32(0, info.length, true);
    v.setUint32(4, 36, true);
    v.setUint32(8, 1, true);
    v.setUint32(12, 36, true);
    v.setUint32(16, 36 + volume.length, true);
    v.setUint32(24, 36 + volume.length + base.length, true);
    v.setUint32(28, 36 + volume.length + base.length + suffix.length, true);
    v.setUint32(
      32,
      36 + volume.length + base.length + suffix.length + uw.length,
      true,
    );
  }
  const values = [
    "Local sample shortcut",
    "..\\sample.exe",
    "C:\\Tools",
    '--test "https://example.invalid/x"',
    "C:\\Tools\\sample.ico",
  ];
  const strings = values.map((value) => {
    const bytes = unicode ? wide(value) : enc.encode(value),
      prefix = new Uint8Array(2);
    new DataView(prefix.buffer).setUint16(0, value.length, true);
    return join(prefix, bytes);
  });
  const env = new Uint8Array(788),
    e = new DataView(env.buffer);
  e.setUint32(0, 788, true);
  e.setUint32(4, 0xa0000001, true);
  env.set(enc.encode("%TEMP%\\sample.exe\0"), 8);
  env.set(wide("%TEMP%\\sample.exe\0"), 268);
  const tracker = new Uint8Array(96),
    t = new DataView(tracker.buffer);
  t.setUint32(0, 96, true);
  t.setUint32(4, 0xa0000003, true);
  t.setUint32(8, 88, true);
  tracker.set(enc.encode("WORKSTATION\0"), 16);
  return join(header, info, ...strings, env, tracker, new Uint8Array(4));
}
export function harSample(count = 205) {
  return {
    log: {
      version: "1.2",
      creator: { name: "Synthetic fixture", version: "1" },
      entries: Array.from({ length: count }, (_, i) => ({
        startedDateTime: new Date(
          Date.parse("2026-01-01T10:00:00Z") + i * 20,
        ).toISOString(),
        time: 20 + i,
        request: {
          method: i === 1 ? "POST" : "GET",
          url: `https://example.invalid/${i}?access_token=secret-token&view=normal`,
          httpVersion: "HTTP/2",
          headers: [
            { name: "Authorization", value: "Bearer secret-token" },
            {
              name: "Referer",
              value: "https://example.invalid/?password=secret-referrer",
            },
          ],
          cookies: [{ name: "session", value: "secret-cookie" }],
          queryString: [{ name: "access_token", value: "secret-token" }],
          ...(i === 1
            ? {
                postData: {
                  mimeType: "application/json",
                  text: '{"password":"secret-body"}',
                },
              }
            : {}),
        },
        response: {
          status: i === 0 ? 302 : i === 1 ? 503 : 200,
          statusText: i === 1 ? "Unavailable" : "OK",
          headers:
            i === 0
              ? [
                  {
                    name: "Location",
                    value: "https://example.invalid/next?token=secret-redirect",
                  },
                ]
              : [],
          cookies: [],
          bodySize: 100,
          headersSize: 50,
          redirectURL:
            i === 0 ? "https://example.invalid/next?token=secret-redirect" : "",
          content: {
            size: 200,
            mimeType: "application/json",
            text: "omitted response body",
          },
        },
        timings: {
          blocked: 1,
          dns: 2,
          connect: 4,
          ssl: 3,
          send: 1,
          wait: 10 + i,
          receive: 2,
        },
      })),
    },
  };
}
function crc(bytes) {
  let crc = 0xffffffff;
  for (const byte of bytes) {
    crc ^= byte;
    for (let i = 0; i < 8; i++)
      crc = crc & 1 ? 0xedb88320 ^ (crc >>> 1) : crc >>> 1;
  }
  return (crc ^ 0xffffffff) >>> 0;
}
function chunk(type, payload) {
  const b = new Uint8Array(12 + payload.length),
    v = new DataView(b.buffer);
  v.setUint32(0, payload.length);
  b.set(enc.encode(type), 4);
  b.set(payload, 8);
  v.setUint32(8 + payload.length, crc(b.subarray(4, 8 + payload.length)));
  return b;
}
const ihdr = new Uint8Array(13),
  iv = new DataView(ihdr.buffer);
iv.setUint32(0, 1);
iv.setUint32(4, 1);
ihdr[8] = 8;
ihdr[9] = 6;
export const pngSample = join(
  Uint8Array.from([137, 80, 78, 71, 13, 10, 26, 10]),
  chunk("IHDR", ihdr),
  chunk("IDAT", deflateSync(Uint8Array.from([0, 255, 0, 0, 255]))),
  chunk("IEND", new Uint8Array()),
);
export const gifSample = Uint8Array.from(
  Buffer.from("R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==", "base64"),
);
export const jpegSample = Uint8Array.from([
  255, 216, 255, 192, 0, 11, 8, 0, 1, 0, 1, 1, 1, 17, 0, 255, 218, 0, 8, 1, 1,
  0, 0, 63, 0, 1, 255, 0, 2, 255, 217,
]);
export const binarySample = join(
  enc.encode("prefix\0https://example.invalid/path\0C:\\Tools\\sample.exe\0"),
  new Uint8Array(4),
  wide("UTF16 café sample"),
  new Uint8Array(4),
  pngSample,
  new Uint8Array(4),
  gifSample,
  new Uint8Array(4),
  jpegSample,
  new Uint8Array(4),
  enc.encode("%PDF-1.7\n"),
  Uint8Array.from([80, 75, 3, 4, 0, 0, 0, 0]),
);
