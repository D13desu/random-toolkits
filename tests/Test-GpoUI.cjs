const { chromium } = require("playwright");
const assert = require("node:assert/strict");
const report = (
  state = "Enabled",
  origin = "11111111-1111-1111-1111-111111111111",
  prefix = "r",
  timestamp = "today",
) =>
  `<?xml version="1.0"?><${prefix}:Rsop xmlns:${prefix}="http://www.microsoft.com/GroupPolicy/Rsop" xmlns:p="urn:policy" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><${prefix}:CreationTime>${timestamp}</${prefix}:CreationTime><${prefix}:ComputerResults><${prefix}:Name>PC</${prefix}:Name><${prefix}:GPO><${prefix}:Name>Baseline</${prefix}:Name><${prefix}:Identifier><${prefix}:Identifier>{11111111-1111-1111-1111-111111111111}</${prefix}:Identifier></${prefix}:Identifier><${prefix}:AccessDenied>false</${prefix}:AccessDenied><${prefix}:FilterAllowed>true</${prefix}:FilterAllowed></${prefix}:GPO><${prefix}:ExtensionData><${prefix}:Extension xsi:type="p:RegistrySettings"><p:Policy><p:Name>Test policy</p:Name><p:State>${state}</p:State><p:GPO><${prefix}:Identifier>{${origin}}</${prefix}:Identifier><${prefix}:Name>Winning policy</${prefix}:Name></p:GPO></p:Policy></${prefix}:Extension></${prefix}:ExtensionData></${prefix}:ComputerResults></${prefix}:Rsop>`;
(async () => {
  const b = await chromium.launch({
    executablePath: "/usr/bin/chromium",
    args: ["--no-sandbox"],
  });
  try {
    const p = await b.newPage(),
      errors = [],
      external = [];
    p.on("pageerror", (e) => errors.push(e.message));
    p.on("request", (r) => {
      if (!r.url().startsWith("http://127.0.0.1:8765")) external.push(r.url());
    });
    await p.goto("http://127.0.0.1:8765/gpo/");
    const result = await p.evaluate(
      async ([a, b]) => {
        const { parseReport, compareReports } = await import("/gpo/parser.mjs");
        return compareReports(parseReport(a), parseReport(b));
      },
      [report(), report("Enabled", undefined, "z", "tomorrow")],
    );
    assert.equal(result.length, 0);
    const parse = await p.evaluate(async () => {
      const { parseReport } = await import("/gpo/parser.mjs");
      return [
        "<Rsop/>",
        '<!DOCTYPE x [<!ENTITY a SYSTEM "https://bad.invalid">]><x/>',
        "<x>",
      ].map((s) => {
        try {
          parseReport(s);
          return false;
        } catch {
          return true;
        }
      });
    });
    assert.deepEqual(parse, [true, true, true]);
    for (const [id, source] of [
      ["a", report()],
      ["b", report("Disabled", "22222222-2222-2222-2222-222222222222")],
    ])
      await p
        .locator("#" + id)
        .setInputFiles({
          name: id + ".xml",
          mimeType: "application/xml",
          buffer: Buffer.from(source),
        });
    await p.locator("#compare").click();
    await p.waitForFunction(() =>
      document
        .querySelector("#status")
        .textContent.startsWith("Comparison complete"),
    );
    assert.match(await p.locator("#count").innerText(), /1 total/);
    await p.locator("#rows button").click();
    assert.match(await p.locator("#before").innerText(), /Enabled/);
    assert.match(await p.locator("#after").innerText(), /22222222/);
    const download = p.waitForEvent("download");
    await p.locator("#export").click();
    const d = await download;
    const fs = require("node:fs/promises");
    const exported = JSON.parse(await fs.readFile(await d.path(), "utf8"));
    assert.match(exported.a.file.sha256, /^[a-f0-9]{64}$/);
    assert.equal(exported.differences.length, 1);
    await p.setViewportSize({ width: 390, height: 844 });
    assert.ok(
      await p.evaluate(
        () => document.documentElement.scrollWidth <= innerWidth,
      ),
    );
    await p.locator("#clear").click();
    assert.equal(await p.locator("#results").isVisible(), false);
    assert.equal(await p.locator("#a").inputValue(), "");
    assert.deepEqual(errors, []);
    assert.deepEqual(external, []);
    console.log(
      "PASS: GPO XML extraction, namespace/timestamp noise, validation, setting/origin differences, export, clear and mobile. No external requests.",
    );
  } finally {
    await b.close();
  }
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
