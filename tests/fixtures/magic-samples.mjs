// Generated format headers and minimal text documents only; no client evidence.
const encode = (value) => new TextEncoder().encode(value);
function bencode(value) {
  if (typeof value === "string") return `${encode(value).length}:${value}`;
  if (typeof value === "number") return `i${value}e`;
  return (
    "d" +
    Object.keys(value)
      .sort()
      .map((key) => bencode(key) + bencode(value[key]))
      .join("") +
    "e"
  );
}
const access = new Uint8Array(4096);
access.set([0, 1, 0, 0]);
access.set(encode("Standard Jet DB\0"), 4);
const iso = new Uint8Array(65536);
iso[32768] = 1;
iso.set(encode("CD001"), 32769);
iso[32774] = 1;
const mp4 = Uint8Array.from([
  0,
  0,
  0,
  24,
  ...encode("ftypisom"),
  0,
  0,
  2,
  0,
  ...encode("isomiso2"),
]);
export const magicSamples = [
  {
    name: "renamed.bin",
    bytes: encode("{\\rtf1\\ansi Local example.}"),
    expected: /Rich Text Format/i,
  },
  {
    name: "database.bin",
    bytes: access,
    expected: /Microsoft Access Database/i,
  },
  { name: "disk.bin", bytes: iso, expected: /ISO 9660|ISO9660/i },
  {
    name: "document.bin",
    bytes: encode(
      "%!PS-Adobe-3.0\n%%Title: Local example\n%%Pages: 0\n%%EOF\n",
    ),
    expected: /PostScript/i,
  },
  {
    name: "data.bin",
    bytes: encode('{"name":"example","items":[1,2,3]}\n'),
    expected: /JSON/i,
  },
  {
    name: "xml.bin",
    bytes: encode('<?xml version="1.0"?><root><name>Example</name></root>\n'),
    expected: /XML/i,
  },
  { name: "video.bin", bytes: mp4, expected: /MP4|ISO Media/i },
  {
    name: "sample.bin",
    bytes: encode(
      bencode({
        announce: "https://tracker.example.invalid/announce",
        info: {
          length: 12,
          name: "sample.txt",
          "piece length": 16384,
          pieces: "01234567890123456789",
        },
      }),
    ),
    expected: /BitTorrent/i,
  },
  { name: "empty.bin", bytes: new Uint8Array(), expected: /empty/i },
];
