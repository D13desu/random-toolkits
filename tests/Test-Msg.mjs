import { test } from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import {
  makeMsg,
  attachmentBytes,
  nestedEml,
  literalRtf,
} from "./fixtures/msg-sample.mjs";
import { readMessage } from "../eml/reader.mjs";
import { decompressRTF, rtfText } from "../eml/rtf.mjs";
const hash = (b) => createHash("sha256").update(b).digest("hex");
test("MSG properties, passive bodies and exact evidence bytes", async () => {
  const bytes = makeMsg(),
    a = await readMessage(bytes, { name: "sample.msg" }),
    r = a.report;
  assert.equal(r.format, "msg");
  assert.equal(r.subject, "Synthetic MSG example");
  assert.equal(r.sha256, hash(bytes));
  assert.equal(r.headers.length, 0);
  assert.equal(r.authentication.reports.length, 0);
  assert.match(r.evidenceNote, /unavailable/i);
  assert.equal(r.attachments.length, 3);
  assert.deepEqual(a.payloads.get("msg-attachment-0"), attachmentBytes);
  assert.equal(r.attachments[0].sha256, hash(attachmentBytes));
  assert.ok(r.bodies.some((b) => b.text.includes("Plain message body")));
  assert.ok(r.bodies.some((b) => b.type === "text/rtf"));
  assert.ok(r.links.some((l) => JSON.stringify(l).includes("target.invalid")));
  const eml = await readMessage(a.payloads.get("msg-attachment-1"), {
    name: "original.eml",
  });
  assert.equal(eml.report.subject, "Separate attached original");
  assert.equal(eml.report.sha256, hash(nestedEml));
  const child = await a.nested.get("msg-attachment-2")();
  assert.equal(child.report.subject, "Embedded Outlook message");
  assert.equal(child.report.originalAvailable, false);
  assert.equal(child.report.sha256, null);
  assert.equal(child.report.headers.length, 0);
  assert.equal(child.report.msg.sourceContainer.sha256, r.sha256);
});
test("preserved headers take precedence without reusing original MIME envelope", async () => {
  const { report: r } = await readMessage(makeMsg({ headers: true }), {
    name: "saved.msg",
  });
  assert.equal(r.subject, "Preserved header subject");
  assert.equal(r.from[0].address, "preserved@headers.invalid");
  assert.ok(r.authentication.reports.length);
  assert.equal(r.msg.preservedInternetHeaders, true);
  assert.ok(r.bodies.length >= 3);
});
test("malformed compound input and compressed RTF reject safely", async () => {
  const bytes = makeMsg();
  await assert.rejects(readMessage(bytes.subarray(0, bytes.length - 1)));
  const corrupt = bytes.slice();
  new DataView(corrupt.buffer).setUint32(48, 0xfffffffa, true);
  await assert.rejects(readMessage(corrupt));
  const rtf = literalRtf("{\\rtf1 Hello\\par World}");
  assert.match(rtfText(decompressRTF(rtf)).text, /Hello\nWorld/);
  rtf[16] ^= 1;
  assert.throws(() => decompressRTF(rtf), /CRC/i);
});
