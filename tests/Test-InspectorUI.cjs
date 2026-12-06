const { chromium } = require("playwright");
const assert = require("node:assert/strict");
const fs = require("node:fs/promises");
const { createHash } = require("node:crypto");
(async () => {
  const { samplePe } = await import("./fixtures/pe-sample.mjs"),
    base = process.env.BROWSER_TEST_URL || "http://127.0.0.1:8765";
  const browser = await chromium.launch({
    executablePath: process.env.CHROMIUM_PATH || "/usr/bin/chromium",
    args: ["--no-sandbox"],
  });
  try {
    const context = await browser.newContext({
      viewport: { width: 1440, height: 1000 },
      acceptDownloads: true,
    });
    const page = await context.newPage(),
      errors = [],
      external = [];
    page.on("pageerror", (e) => errors.push(e.message));
    page.on("request", (r) => {
      if (
        new URL(r.url()).origin !== new URL(base).origin ||
        r.method() !== "GET"
      )
        external.push(r.url());
    });
    await page.goto(base + "/inspect/#xml");
    const result = await page.evaluate(async () => {
      const { parseXml, formatXml } = await import("./xml.mjs");
      const cases = [
        '<?xml version="1.0" standalone="yes"?><r>\u00a0<a/>\u2003</r>',
        '<root><item a="a&#10;b&#9;c&#13;d &amp; &quot;">x</item><item/></root>',
        "<p>Hello <b>world</b> !</p>",
        '<r xml:space="preserve"> <a/> <b xml:space="default"><c/><d/></b> </r>',
        '<r xmlns="urn:test" xmlns:x="urn:x"><x:a> &lt;&amp;&gt; </x:a><![CDATA[<evil/>]]><!-- end --></r>',
        "<r>   </r>",
      ];
      return cases.map((source) => {
        const before = parseXml(source),
          out = formatXml(before),
          after = parseXml(out);
        function signature(node, preserve = false) {
          if (node.nodeType === 1) {
            const setting = node.getAttributeNS(
              "http://www.w3.org/XML/1998/namespace",
              "space",
            );
            if (setting === "preserve") preserve = true;
            else if (setting === "default") preserve = false;
            const children = Array.from(node.childNodes),
              structured =
                !preserve &&
                children.some((c) => c.nodeType === 1) &&
                !children.some(
                  (c) =>
                    c.nodeType === 4 || (c.nodeType === 3 && /\S/.test(c.data)),
                );
            return [
              node.nodeName,
              Array.from(node.attributes, (a) => [a.name, a.value]),
              children
                .filter(
                  (c) =>
                    !(structured && c.nodeType === 3 && !/\S/.test(c.data)),
                )
                .map((c) => signature(c, preserve)),
            ];
          }
          return [node.nodeType, node.nodeValue];
        }
        return {
          out,
          before: signature(before.documentElement),
          after: signature(after.documentElement),
        };
      });
    });
    assert.match(result[0].out, /standalone="yes"/);
    assert.match(result[0].out, /<r>\u00a0<a\/>\u2003<\/r>/);
    for (const value of result) assert.deepEqual(value.before, value.after);
    assert.match(result[2].out, /<p>Hello <b>world<\/b> !<\/p>/);
    for (const [source, pattern] of [
      ['<!DOCTYPE r SYSTEM "https://example.invalid/a"><r/>', /DTD/],
      ["<r><a></r>", /error|mismatch/i],
      ["<r>".repeat(130) + "</r>".repeat(130), /levels/],
    ]) {
      await page.locator("#xml-input").fill(source);
      await page.locator("#format").click();
      assert.match(await page.locator("#xml-status").innerText(), pattern);
      assert.equal(await page.locator("#xml-results").isVisible(), false);
    }
    await page
      .locator("#xml-input")
      .fill(
        '<?xml-stylesheet href="https://example.invalid/x"?><r xmlns:s="urn:sample"><s:item key="needle">Hello &lt;script&gt;</s:item><a/><b/></r>',
      );
    await page.locator("#format").click();
    assert.match(await page.locator("#xml-status").innerText(), /Valid XML/);
    await page.locator('[data-select="0"]').focus();
    await page.keyboard.press("ArrowDown");
    assert.match(await page.locator("#node-detail").innerText(), /s:item\[1\]/);
    await page.locator("#tree-search").fill("needle");
    assert.match(await page.locator("#tree-count").innerText(), /2 nodes/);
    const [xml] = await Promise.all([
      page.waitForEvent("download"),
      page.locator("#save-xml").click(),
    ]);
    assert.match(
      await fs.readFile(await xml.path(), "utf8"),
      /encoding="UTF-8"/,
    );
    await page.locator("#xml-file").setInputFiles({
      name: "utf16.xml",
      mimeType: "application/xml",
      buffer: Buffer.concat([
        Buffer.from([255, 254]),
        Buffer.from("<r>café</r>", "utf16le"),
      ]),
    });
    await page.waitForFunction(() =>
      document.getElementById("xml-input").value.includes("café"),
    );
    await page.locator("#format").click();
    assert.match(await page.locator("#xml-output").innerText(), /café/);
    await page.goto(base + "/inspect/#file");
    const bytes = Buffer.from(samplePe(true));
    await page.locator("#file-input").setInputFiles({
      name: "sample.exe",
      mimeType: "application/octet-stream",
      buffer: bytes,
    });
    await page.locator("#analyse").click();
    await page.waitForFunction(() =>
      document
        .getElementById("file-status")
        .textContent.startsWith("Inspection complete"),
    );
    assert.match(await page.locator("#file-summary").innerText(), /PE32\+/);
    assert.match(await page.locator("#pe-headers").innerText(), /x64/);
    assert.match(await page.locator("#imports").innerText(), /KERNEL32.dll/);
    assert.match(await page.locator("#signature").innerText(), /NOT verified/);
    await page.locator("#imports summary").click();
    assert.match(await page.locator("#imports").innerText(), /CreateFileW/);
    const [json] = await Promise.all([
      page.waitForEvent("download"),
      page.locator("#export").click(),
    ]);
    const report = JSON.parse(await fs.readFile(await json.path(), "utf8"));
    assert.equal(
      report.sha256,
      createHash("sha256").update(bytes).digest("hex"),
    );
    assert.equal(report.pe.resources[0].type, "Manifest");
    assert.match(report.identification.engine, /libmagic 5.48/);
    assert.equal(report.identification.fallback, undefined);
    assert.match(report.format, /PE32\+/);
    await page.setViewportSize({ width: 390, height: 844 });
    assert.equal(
      await page.evaluate(
        () => document.documentElement.scrollWidth <= innerWidth,
      ),
      true,
    );
    await page.screenshot({
      path: "/tmp/file-inspector-mobile.png",
      fullPage: true,
    });
    await page.setViewportSize({ width: 1440, height: 1000 });
    await page.screenshot({ path: "/tmp/file-inspector.png", fullPage: true });
    await page.locator("#clear-file").click();
    assert.equal(await page.locator("#file-results").isVisible(), false);
    assert.equal(await page.locator("#imports").innerText(), "");
    assert.equal(await page.evaluate(() => localStorage.length), 0);
    assert.deepEqual(await page.evaluate(() => caches.keys()), []);
    await page.evaluate(() => {
      const bytes = new Uint8Array(100 * 1024 * 1024);
      bytes.set([137, 80, 78, 71, 13, 10, 26, 10]);
      const transfer = new DataTransfer();
      transfer.items.add(new File([bytes], "large.png"));
      const input = document.getElementById("file-input");
      input.files = transfer.files;
      input.dispatchEvent(new Event("change"));
    });
    await page.locator("#analyse").click();
    await page.waitForFunction(
      () =>
        document
          .getElementById("file-status")
          .textContent.startsWith("Inspection complete"),
      null,
      { timeout: 30000 },
    );
    assert.match(await page.locator("#file-summary").innerText(), /104857600/);
    assert.match(
      await page.locator("#file-summary").innerText(),
      /libmagic 5.48/,
    );
    await page.evaluate(() => {
      const transfer = new DataTransfer();
      transfer.items.add(
        new File([new Uint8Array(100 * 1024 * 1024 + 1)], "too-large.bin"),
      );
      const input = document.getElementById("file-input");
      input.files = transfer.files;
      input.dispatchEvent(new Event("change"));
    });
    await page.locator("#analyse").click();
    assert.match(
      await page.locator("#file-status").innerText(),
      /exceeds 100 MiB/,
    );
    assert.equal(await page.locator("#file-results").isVisible(), false);

    await page.goto(base + "/inspect/#xml");
    await page
      .locator("#xml-input")
      .fill(
        '<root><name>Example</name><settings enabled="true"><mode>local</mode><limit>100</limit></settings></root>',
      );
    await page.locator("#format").click();
    await page.screenshot({ path: "/tmp/xml-inspector.png", fullPage: true });
    await page.setViewportSize({ width: 320, height: 700 });
    assert.equal(
      await page.evaluate(
        () => document.documentElement.scrollWidth <= innerWidth,
      ),
      true,
    );
    await page.locator("#clear-xml").click();
    assert.equal(await page.locator("#xml-output").innerText(), "");
    const cancellation = await context.newPage();
    await cancellation.addInitScript(() => {
      window.stopped = 0;
      window.Worker = class {
        postMessage() {}
        terminate() {
          window.stopped++;
        }
      };
    });
    await cancellation.goto(base + "/inspect/#file");
    await cancellation.locator("#file-input").setInputFiles({
      name: "waiting.bin",
      mimeType: "application/octet-stream",
      buffer: bytes,
    });
    await cancellation.locator("#analyse").click();
    await cancellation.locator("#cancel").click();
    assert.match(
      await cancellation.locator("#file-status").innerText(),
      /cancelled/,
    );
    assert.equal(await cancellation.evaluate(() => stopped), 1);
    assert.deepEqual(errors, []);
    assert.deepEqual(external, []);
    console.log(
      "PASS: native XML semantic round trips, DTD/depth/invalid rejection, tree/search/arrows, UTF-16 input and download; PE worker, imports, report SHA-256, clear/cancel, mobile, no external requests or storage.",
    );
  } finally {
    await browser.close();
  }
})().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
