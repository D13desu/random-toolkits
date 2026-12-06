import { test } from "node:test";
import assert from "node:assert/strict";
import { parseHar, harEntryView, redactUrl } from "../forensics/har.mjs";
import { parseLnk } from "../forensics/lnk.mjs";
import { analyseBinary } from "../forensics/binary.mjs";
import {
  harSample,
  lnkSample,
  binarySample,
  pngSample,
  gifSample,
  jpegSample,
} from "./fixtures/forensics-samples.mjs";
const buffer = (bytes) =>
  bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
test("HAR summary, timings, redirects, sensitive findings and redacted report", () => {
  const r = parseHar(JSON.stringify(harSample()));
  assert.equal(r.entries.length, 205);
  assert.equal(r.summary.errors, 1);
  assert.equal(r.summary.redirects, 1);
  assert.equal(r.summary.knownTransferBytes, 205 * 150);
  assert.equal(r.entries[1].relativeStart, 20);
  assert.equal(r.entries[0].timings.ssl, 3);
  assert.ok(r.entries[0].sensitive.includes("Request header: Authorization"));
  for (const e of r.entries) {
    const safe = JSON.stringify(harEntryView(e));
    assert.doesNotMatch(
      safe,
      /secret-token|secret-cookie|secret-body|secret-redirect|secret-referrer|omitted response body/,
    );
  }
  assert.match(JSON.stringify(harEntryView(r.entries[1], true)), /secret-body/);
});
test("HAR missing transfer/timings and malformed structures are explicit", () => {
  const s = harSample(1);
  delete s.log.entries[0].time;
  s.log.entries[0].response.bodySize = -1;
  s.log.entries[0].timings.ssl = 100;
  s.log.entries[0].timings.dns = -1;
  s.log.entries[0].startedDateTime = "invalid";
  s.log.entries.push({});
  const r = parseHar(JSON.stringify(s));
  assert.equal(r.entries[0].time, 18);
  assert.equal(r.entries[0].transferBytes, null);
  assert.equal(r.entries[0].start, null);
  assert.equal(r.summary.unknownTransferRequests, 1);
  assert.match(r.warnings.join(" "), /malformed/);
  assert.throws(() => parseHar("{}"), /log.entries/);
  assert.throws(() => parseHar("{"), SyntaxError);
  assert.throws(
    () => parseHar(JSON.stringify({ log: { entries: Array(50001).fill({}) } })),
    /50,000/,
  );
  assert.equal(redactUrl("javascript:alert(1)"), "[non-web URL hidden]");
});
for (const unicode of [true, false])
  test(`LNK local metadata and ${unicode ? "Unicode" : "ANSI"} StringData`, () => {
    const r = parseLnk(buffer(lnkSample({ unicode })));
    assert.equal(r.target.localBasePath, "C:\\Tools\\café.exe");
    assert.equal(r.target.volume.serial, "0x1234abcd");
    assert.equal(r.header.targetCreationTime, "2026-01-02T03:04:05.000Z");
    assert.ok(r.header.flagNames.includes("PreferEnvironmentPath"));
    assert.equal(r.strings.workingDirectory, "C:\\Tools");
    assert.match(r.strings.arguments, /--test/);
    assert.equal(r.target.environmentPath, "%TEMP%\\sample.exe");
    assert.equal(r.extraBlocks[1].machineID, "WORKSTATION");
  });
test("LNK UNC paths remain stored text, malformed offsets and strings fail bounds", () => {
  const bytes = lnkSample({ network: true }),
    r = parseLnk(buffer(bytes));
  assert.equal(r.target.network.share, "\\\\server.example.invalid\\share");
  const bad = lnkSample();
  new DataView(bad.buffer).setUint32(76 + 28, 0xffffffff, true);
  assert.throws(() => parseLnk(buffer(bad)), /out-of-range/);
  for (const n of [0, 20, 75, 100, bytes.length - 20])
    assert.throws(() => parseLnk(buffer(bytes.subarray(0, n))));
  const wrong = lnkSample();
  wrong[4] = 0;
  assert.throws(() => parseLnk(buffer(wrong)), /header/);
});
test("ASCII and UTF16 string extraction provides exact offsets, URL/path categorisation and limits", () => {
  const r = analyseBinary(buffer(binarySample));
  const url = r.strings.find((s) => s.text === "https://example.invalid/path");
  assert.equal(url.offset, 7);
  assert.equal(url.category, "URL");
  assert.ok(
    r.strings.some(
      (s) => s.text === "UTF16 café sample" && s.encoding === "UTF-16LE",
    ),
  );
  assert.ok(r.strings.some((s) => s.category === "Path"));
  const big = analyseBinary(new TextEncoder().encode("A".repeat(5000)).buffer);
  assert.equal(big.strings[0].characters, 5000);
  assert.equal(big.strings[0].text.length, 4096);
  assert.equal(big.strings[0].truncated, true);
  assert.throws(() => analyseBinary(new ArrayBuffer(0), 3), /4–256/);
});
test("Carving recovers exact PNG/GIF/JPEG spans; PDF/ZIP remain candidates", () => {
  const r = analyseBinary(buffer(binarySample));
  for (const [type, original] of [
    ["PNG", pngSample],
    ["GIF", gifSample],
    ["JPEG", jpegSample],
  ]) {
    const hit = r.hits.find((h) => h.type === type);
    assert.equal(hit.extractable, true, JSON.stringify(hit));
    assert.deepEqual(binarySample.slice(hit.offset, hit.end), original);
  }
  for (const type of ["PDF", "ZIP"])
    assert.equal(r.hits.find((h) => h.type === type).extractable, false);
});
test("Truncated boundaries and bad PNG CRCs never allow extraction", () => {
  for (const bytes of [pngSample, gifSample, jpegSample]) {
    const r = analyseBinary(buffer(bytes.subarray(0, bytes.length - 2)));
    assert.equal(r.hits[0].extractable, false);
  }
  const bad = pngSample.slice();
  bad[30] ^= 1;
  const hit = analyseBinary(buffer(bad)).hits[0];
  assert.equal(hit.extractable, false);
  assert.match(hit.reason, /CRC/);
});
test("Malformed random data remains bounded in LNK/binary readers", () => {
  let seed = 17;
  for (let n = 0; n < 200; n++) {
    const b = new Uint8Array(64 + n);
    for (let i = 0; i < b.length; i++) {
      seed = (seed * 1664525 + 1013904223) >>> 0;
      b[i] = seed & 255;
    }
    assert.doesNotThrow(() => analyseBinary(b.buffer));
    assert.throws(() => parseLnk(b.buffer));
  }
});

test("LNK target IDList is bounded and counted without resolution", () => {
  const original = lnkSample(),
    bytes = new Uint8Array(original.length + 10);
  bytes.set(original.subarray(0, 76));
  bytes.set([8, 0, 6, 0, 1, 2, 3, 4, 0, 0], 76);
  bytes.set(original.subarray(76), 86);
  const view = new DataView(bytes.buffer);
  view.setUint32(20, view.getUint32(20, true) | 1, true);
  const r = parseLnk(bytes.buffer);
  assert.equal(r.target.idList.items, 1);
  assert.equal(r.target.idList.bytes, 8);
  assert.match(r.target.localBasePath, /café/);
  view.setUint16(78, 10000, true);
  assert.throws(() => parseLnk(bytes.buffer), /out-of-range/);
});
test("UTF16 big-endian strings at an odd byte offset and string run cap", () => {
  const text = "Wide café value",
    bytes = new Uint8Array(text.length * 2 + 8);
  for (let i = 0; i < text.length; i++)
    new DataView(bytes.buffer).setUint16(3 + i * 2, text.charCodeAt(i));
  const r = analyseBinary(bytes.buffer);
  assert.ok(
    r.strings.some(
      (s) => s.encoding === "UTF-16BE" && s.offset === 3 && s.text === text,
    ),
  );
  const repeated = new TextEncoder().encode("test\0".repeat(50002));
  const limited = analyseBinary(repeated.buffer);
  assert.ok(limited.strings.length <= 50000);
  assert.match(limited.warnings.join(" "), /50,000/);
});

test("HAR unavailable total duration remains unknown rather than measured zero", () => {
  const sample = harSample(1);
  delete sample.log.entries[0].time;
  delete sample.log.entries[0].timings;
  const entry = parseHar(JSON.stringify(sample)).entries[0];
  assert.equal(entry.time, null);
  assert.equal(entry.durationSource, "Unavailable");
});
