const { chromium } = require("playwright");
const assert = require("node:assert/strict");
(async () => {
  const { magicSamples } = await import("./fixtures/magic-samples.mjs");
  const base = process.env.BROWSER_TEST_URL || "http://127.0.0.1:8765";
  const browser = await chromium.launch({
    executablePath: process.env.CHROMIUM_PATH || "/usr/bin/chromium",
    args: ["--no-sandbox"],
  });
  try {
    const context = await browser.newContext(),
      page = await context.newPage(),
      requests = [],
      errors = [],
      violations = [];
    page.on("request", (r) =>
      requests.push({ url: r.url(), method: r.method() }),
    );
    page.on("pageerror", (e) => errors.push(e.message));
    await page.addInitScript(() => {
      document.addEventListener("securitypolicyviolation", (e) =>
        console.error("CSP violation: " + e.violatedDirective),
      );
    });
    page.on("console", (m) => {
      if (m.text().startsWith("CSP violation:")) violations.push(m.text());
    });
    await page.goto(base + "/inspect/#xml");
    await page.locator("#xml-input").fill("<root/>");
    await page.locator("#format").click();
    assert.equal(
      requests.some((r) => r.url.includes("/vendor/libmagic")),
      false,
      "XML must not download libmagic",
    );
    await page.goto(base + "/inspect/#file");
    assert.equal(
      requests.some((r) => r.url.includes("/vendor/libmagic")),
      false,
      "Opening inspector must not download the engine before inspection",
    );
    for (const sample of magicSamples) {
      await page
        .locator("#file-input")
        .setInputFiles({
          name: sample.name,
          mimeType: "application/octet-stream",
          buffer: Buffer.from(sample.bytes),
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
      assert.match(
        await page.locator("#file-summary").innerText(),
        sample.expected,
      );
      assert.match(
        await page.locator("#file-summary").innerText(),
        /libmagic 5.48/,
      );
      assert.doesNotMatch(
        await page.locator("#file-status").innerText(),
        /Basic detection only/,
      );
      if (sample.name === "database.bin") {
        await page.screenshot({
          path: "/tmp/libmagic-inspector.png",
          fullPage: true,
        });
        await page.setViewportSize({ width: 390, height: 844 });
        assert.equal(
          await page.evaluate(
            () => document.documentElement.scrollWidth <= innerWidth,
          ),
          true,
        );
        await page.setViewportSize({ width: 1280, height: 720 });
      }
    }
    assert.ok(
      requests.some((r) => r.url.endsWith("/vendor/libmagic-wrapper.wasm")),
    );
    assert.deepEqual(
      requests.filter(
        (r) =>
          new URL(r.url).origin !== new URL(base).origin || r.method !== "GET",
      ),
      [],
    );
    assert.deepEqual(errors, []);
    assert.deepEqual(violations, []);
    assert.equal(await page.evaluate(() => localStorage.length), 0);
    assert.deepEqual(await page.evaluate(() => caches.keys()), []);
    // Network failure is visible, while the basic detector remains useful.
    const blocked = await context.newPage();
    await blocked.route("**/vendor/libmagic-wrapper.wasm", (route) =>
      route.abort(),
    );
    await blocked.goto(base + "/inspect/#file");
    await blocked
      .locator("#file-input")
      .setInputFiles({
        name: "sample.pdf",
        mimeType: "application/octet-stream",
        buffer: Buffer.from("%PDF-1.7\n"),
      });
    await blocked.locator("#analyse").click();
    await blocked.waitForFunction(
      () =>
        document
          .getElementById("file-status")
          .textContent.startsWith("Inspection complete"),
      null,
      { timeout: 30000 },
    );
    assert.match(
      await blocked.locator("#file-status").innerText(),
      /Basic detection only/,
    );
    assert.match(
      await blocked.locator("#file-summary").innerText(),
      /fallback/,
    );
    assert.match(
      await blocked.locator("#warnings").innerText(),
      /libmagic identification was unavailable/,
    );
    // A stuck worker is stopped by the watchdog; cancellation must disarm it.
    const timed = await context.newPage();
    await timed.clock.install();
    await timed.addInitScript(() => {
      window.stopped = 0;
      window.Worker = class {
        postMessage() {}
        terminate() {
          window.stopped++;
        }
      };
    });
    await timed.goto(base + "/inspect/#file");
    await timed
      .locator("#file-input")
      .setInputFiles({
        name: "slow.bin",
        mimeType: "application/octet-stream",
        buffer: Buffer.from("x"),
      });
    await timed.locator("#analyse").click();
    await timed.clock.fastForward(46000);
    assert.match(
      await timed.locator("#file-status").innerText(),
      /exceeded 45 seconds/,
    );
    assert.equal(await timed.evaluate(() => stopped), 1);
    await timed.locator("#analyse").click();
    await timed.locator("#cancel").click();
    await timed.clock.fastForward(46000);
    assert.match(await timed.locator("#file-status").innerText(), /cancelled/);
    assert.equal(await timed.evaluate(() => stopped), 2);
    console.log(
      "PASS: bundled libmagic database in browser (RTF, Access, ISO, PostScript, JSON, XML, MP4, torrent, empty), lazy loading, restrictive CSP, local-only requests, no evidence storage, labelled fallback and watchdog/cancellation.",
    );
  } finally {
    await browser.close();
  }
})().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
