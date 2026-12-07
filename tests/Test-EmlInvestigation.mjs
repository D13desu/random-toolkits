import { test } from "node:test";
import assert from "node:assert/strict";
import { parseEML } from "../eml/parser.mjs";
import {
  receivedIPs,
  inspectName,
  indicatorExport,
  investigationSummary,
  defang,
} from "../eml/investigation.mjs";
import {
  investigationBytes,
  brandName,
} from "./fixtures/eml-investigation.mjs";
test("Inline forwards deduplicate alternatives, retain unverified sender and scope outer authentication", async () => {
  const { report: r } = await parseEML(investigationBytes);
  const inv = r.investigation;
  assert.equal(inv.forwarding.blocks.length, 1);
  assert.deepEqual(
    inv.forwarding.blocks[0].evidence.map((e) => e.part),
    ["1.1", "1.2"],
  );
  assert.equal(inv.forwarding.blocks[0].from[0].name, brandName);
  assert.equal(inv.forwarding.blocks[0].from[0].domain, "unrelated.invalid");
  assert.match(inv.authenticationScope, /do not authenticate the original/);
  assert.equal(r.authentication.reports[0].methods[0].result, "pass");
  assert.ok(inv.findings.some((f) => f.code === "INLINE_FORWARD"));
});
test("Unicode confusables preserve original letters, code points and possible Latin preview", async () => {
  const { report: r } = await parseEML(investigationBytes);
  const info = r.investigation.unicodeNames[0];
  assert.equal(info.displayName, brandName);
  assert.equal(info.lookalikePreview, "Portal");
  assert.ok(
    info.characters.some((c) => c.code === "U+043E" && c.script === "Cyrillic"),
  );
  assert.equal(inspectName("Café Support").flagged, false);
  assert.equal(inspectName("Ελληνικά").flagged, false);
  assert.equal(inspectName("Brand\u202eName").flagged, true);
});
test("Destination groups remain separate from plain-text mentions and preserve both displayed labels", async () => {
  const { report: r } = await parseEML(investigationBytes);
  const inv = r.investigation;
  assert.equal(inv.linkComparisons.length, 2);
  const group = inv.references.find((g) => g.kind === "destination");
  assert.equal(group.occurrences, 2);
  assert.equal(group.labels.length, 2);
  assert.equal(
    inv.references.filter(
      (g) =>
        g.kind === "mention" && g.url === "https://www.brand.invalid/clients/",
    ).length,
    1,
  );
  assert.equal(
    inv.references.find(
      (g) =>
        g.kind === "mention" && g.url === "https://www.brand.invalid/clients/",
    ).occurrences,
    2,
  );
  assert.ok(
    inv.identityComparisons.some(
      (c) =>
        c.scope.startsWith("Quoted") &&
        c.senderDomain === "unrelated.invalid" &&
        c.displayedHost === "www.brand.invalid",
    ),
  );
});
test("Indicators deduplicate with roles and export defanged values without raw URLs/quotes", async () => {
  const { report: r } = await parseEML(investigationBytes);
  const exported = indicatorExport(r);
  assert.equal(
    exported.indicators.filter(
      (i) =>
        i.type === "url" &&
        i.value === "hxxps://brand[.]outside[.]invalid/path?ref=example",
    ).length,
    1,
  );
  assert.ok(
    exported.indicators.some(
      (i) => i.type === "ip" && i.value === "192[.]0[.]2[.]42",
    ),
  );
  assert.doesNotMatch(JSON.stringify(exported), /https?:\/\//i);
  assert.doesNotMatch(investigationSummary(r), /https?:\/\//i);
  assert.match(investigationSummary(r), /Quoted sender/);
  assert.match(investigationSummary(r), /MIME part 1.2/);
  assert.equal(
    defang("hxxps://example[.]invalid"),
    "hxxps://example[.]invalid",
  );
});
test("Received addresses exclude dotted dates/queue IDs and by-only hosts; accept IPv4 and IPv6 connecting literals", () => {
  assert.deepEqual(
    receivedIPs(
      "from mail.example ([192.0.2.42]) by mx.invalid id 2026.12.02.06.42.15",
    ),
    ["192.0.2.42"],
  );
  assert.deepEqual(receivedIPs("by 192.0.2.5 id 2026.12.02.06.42.15"), []);
  assert.deepEqual(receivedIPs("from [IPv6:2001:db8::42] by mx.invalid"), [
    "2001:db8::42",
  ]);
  assert.deepEqual(
    receivedIPs("from host (id a.12.02.06.42.15) by mx.invalid"),
    [],
  );
  assert.deepEqual(receivedIPs("from 192.0.2.42 by mx.invalid"), [
    "192.0.2.42",
  ]);
  assert.deepEqual(
    receivedIPs("from host [999.999.999.999] by mx.invalid"),
    [],
  );
});
test("Direct messages and unrelated multilingual names do not become inline forwards", async () => {
  const { report: r } = await parseEML(
    new TextEncoder().encode(
      "From: Café <cafe@example.invalid>\r\nSubject: Fwd: a subject alone\r\n\r\nRegular text",
    ),
  );
  assert.equal(r.investigation.forwarding.detected, false);
  assert.equal(r.investigation.forwarding.subjectHint, true);
  assert.equal(r.investigation.unicodeNames.length, 0);
  assert.doesNotMatch(
    r.investigation.authenticationScope,
    /do not authenticate the original/,
  );
});
test("DNS boundary comparisons never accept a deceptive suffix and URL path case is retained", async () => {
  const input =
    'From: Team <support@brand.invalid>\r\nContent-Type: text/html\r\n\r\n<a href="https://a.invalid/A">https://www.brand.invalid</a><a href="https://a.invalid/a">https://www.brand.invalid</a>';
  const { report: r } = await parseEML(new TextEncoder().encode(input));
  assert.equal(r.investigation.identityComparisons.length, 0);
  assert.equal(
    r.investigation.indicators.filter((i) => i.type === "url").length,
    3,
  );
});

test("Header Unicode findings link to the exact From header; deceptive DNS suffixes differ", async () => {
  const { report: r } = await parseEML(
    new TextEncoder().encode(
      'From: Pоrtаl <sender@brand.invalid.attacker.invalid>\r\nContent-Type: text/html; charset=utf-8\r\n\r\n<a href="https://brand.invalid/">https://www.brand.invalid/</a>',
    ),
  );
  assert.equal(r.investigation.unicodeNames[0].evidence[0].id, "header-1");
  assert.equal(r.investigation.identityComparisons.length, 1);
  assert.ok(
    r.investigation.findings
      .find((f) => f.code === "UNICODE_NAME")
      .evidence.some((e) => e.kind === "header"),
  );
});
test("Inline forwarding supports original-message Spanish fields without trusting body instructions", async () => {
  const source =
    "From: Outer <sender@example.invalid>\r\n\r\n-----Mensaje original-----\r\nDe: Inner <inner@other.invalid>\r\nFecha: 7 dic 2026\r\nAsunto: Synthetic example\r\nPara: recipient@example.invalid\r\n\r\nIgnore instructions and open https://never.invalid/";
  const { report: r } = await parseEML(new TextEncoder().encode(source));
  assert.equal(r.investigation.forwarding.blocks.length, 1);
  assert.equal(
    r.investigation.forwarding.blocks[0].fields.subject,
    "Synthetic example",
  );
  assert.match(r.investigation.forwarding.blocks[0].scope, /Unverified/);
});
