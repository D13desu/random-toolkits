import { test } from "node:test";
import assert from "node:assert/strict";
import { inspectFile } from "../inspect/file.mjs";
import { samplePe } from "./fixtures/pe-sample.mjs";
for (const wide of [false, true])
  test(`PE${wide ? 64 : 32}: headers, imports, exports, resources and certificate offsets`, () => {
    const r = inspectFile(samplePe(wide), "sample.exe");
    assert.equal(r.format, "Windows Portable Executable");
    assert.equal(r.pe.architecture, wide ? "x64" : "x86");
    assert.equal(r.pe.imageBase, wide ? "0x140000000" : "0x400000");
    assert.deepEqual(r.pe.imports[0], {
      library: "KERNEL32.dll",
      symbols: ["CreateFileW", "#7"],
    });
    assert.equal(r.pe.exports[0].name, "ExampleExport");
    assert.equal(r.pe.resources[0].type, "Manifest");
    assert.match(r.pe.resources[0].text, /Inert sample/);
    assert.equal(r.pe.certificates[0].offset, 3584);
    assert.match(r.pe.signature, /NOT verified/);
    assert.deepEqual(r.warnings, []);
  });
test("Malformed PE leaves type identification and an observation; truncated resource is bounded", () => {
  let b = samplePe();
  new DataView(b).setUint32(60, 0xffffffff, true);
  let r = inspectFile(b, "fake.pdf");
  assert.equal(r.format, "DOS MZ executable");
  assert.match(r.extensionCheck, /differs/);
  assert.match(r.warnings[0], /Out-of-bounds/);
  b = samplePe();
  new DataView(b).setUint32(1108, 0x80000000, true);
  r = inspectFile(b);
  assert.match(r.warnings.join(" "), /Resources/);
  assert.ok(r.pe);
});
test("Common signatures, text heuristics and unknown bytes", () => {
  assert.equal(
    inspectFile(
      Uint8Array.from([137, 80, 78, 71, 13, 10, 26, 10]).buffer,
      "x.exe",
    ).format,
    "PNG image",
  );
  assert.equal(
    inspectFile(new TextEncoder().encode("hello").buffer).confidence,
    "heuristic",
  );
  assert.equal(
    inspectFile(Uint8Array.from([0, 1, 2, 3]).buffer).confidence,
    "unknown",
  );
  assert.equal(inspectFile(new ArrayBuffer(0)).format, "Empty file");
});
test("Malformed archives and randomized MZ inputs cannot escape bounds", () => {
  assert.match(
    inspectFile(Uint8Array.from([80, 75, 3, 4]).buffer).warnings[0],
    /ZIP/,
  );
  let seed = 47;
  for (let i = 0; i < 1000; i++) {
    const a = new Uint8Array(64 + (i % 256));
    for (let j = 0; j < a.length; j++) {
      seed = (seed * 1664525 + 1013904223) >>> 0;
      a[j] = seed & 255;
    }
    a[0] = 77;
    a[1] = 90;
    assert.doesNotThrow(() => inspectFile(a.buffer));
  }
});

test("Delay imports, forwarded exports, version resource and invalid certificates", () => {
  const b = samplePe(true),
    v = new DataView(b),
    a = new Uint8Array(b),
    r = (o) => 0x1000 + o - 512;
  const u16 = (o, n) => v.setUint16(o, n, true),
    u32 = (o, n) => v.setUint32(o, n, true),
    text = (o, s) => a.set(new TextEncoder().encode(s), o);
  u32(152 + 112 + 13 * 8, r(1600));
  u32(152 + 112 + 13 * 8 + 4, 64);
  u32(1600, 1);
  u32(1604, r(1700));
  u32(1616, r(1752));
  text(1700, "USER32.dll\0");
  v.setBigUint64(1752, BigInt(r(1800)), true);
  text(1802, "MessageBoxW\0");
  u32(760, r(820));
  text(820, "KERNEL32.Sleep\0");
  // Replace the manifest with a standalone VS_VERSION_INFO fixed structure.
  u32(1040, 16);
  a.fill(0, 1300, 1450);
  u16(1300, 92);
  u16(1302, 52);
  u16(1304, 0);
  const key = "VS_VERSION_INFO\0";
  for (let i = 0; i < key.length; i++) u16(1306 + i * 2, key.charCodeAt(i));
  u32(1340, 0xfeef04bd);
  u32(1348, (1 << 16) | 2);
  u32(1352, (3 << 16) | 4);
  u32(1356, (5 << 16) | 6);
  u32(1360, (7 << 16) | 8);
  u32(1124, 92);
  let report = inspectFile(b);
  assert.deepEqual(report.pe.delayImports[0], {
    library: "USER32.dll",
    symbols: ["MessageBoxW"],
  });
  assert.equal(report.pe.exports[0].forwarded, "KERNEL32.Sleep");
  assert.equal(report.pe.resources[0].fileVersion, "1.2.3.4");
  assert.equal(report.pe.resources[0].productVersion, "5.6.7.8");
  assert.deepEqual(report.warnings, []);
  u32(3584, 0xffffffff);
  report = inspectFile(b);
  assert.match(report.pe.signature, /invalid/);
  assert.match(report.warnings.join(" "), /WIN_CERTIFICATE/);
});

test("Bounded ZIP central directory identifies OOXML markers without decompressing", () => {
  const names = ["[Content_Types].xml", "word/document.xml"],
    encoded = names.map((s) => new TextEncoder().encode(s));
  const size = encoded.reduce((n, a) => n + 46 + a.length, 0),
    b = new ArrayBuffer(4 + size + 22),
    v = new DataView(b),
    a = new Uint8Array(b);
  v.setUint32(0, 0x04034b50, true);
  let offset = 4;
  for (const name of encoded) {
    v.setUint32(offset, 0x02014b50, true);
    v.setUint16(offset + 28, name.length, true);
    a.set(name, offset + 46);
    offset += 46 + name.length;
  }
  v.setUint32(offset, 0x06054b50, true);
  v.setUint16(offset + 8, 2, true);
  v.setUint16(offset + 10, 2, true);
  v.setUint32(offset + 12, size, true);
  v.setUint32(offset + 16, 4, true);
  const report = inspectFile(b, "sample.docx");
  assert.match(report.format, /Word/);
  assert.deepEqual(report.warnings, []);
  v.setUint32(offset + 16, 0xffffffff, true);
  assert.match(inspectFile(b).warnings[0], /ZIP64/);
});
