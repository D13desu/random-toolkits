const { chromium } = require("playwright");
const assert = require("node:assert/strict");
const fs = require("node:fs/promises");
const { createHash } = require("node:crypto");
(async () => {
  const { harSample, lnkSample, binarySample, pngSample } =
    await import("./fixtures/forensics-samples.mjs");
  const base = process.env.BROWSER_TEST_URL || "http://127.0.0.1:8765";
  const browser = await chromium.launch({
    executablePath: process.env.CHROMIUM_PATH || "/usr/bin/chromium",
    args: ["--no-sandbox"],
  });
  try {
    const context = await browser.newContext({
        acceptDownloads: true,
        viewport: { width: 1440, height: 1000 },
      }),
      page = await context.newPage(),
      errors = [],
      external = [],
      posts = [];
    page.on("pageerror", (e) => errors.push(e.message));
    page.on("request", (r) => {
      if (new URL(r.url()).origin !== new URL(base).origin)
        external.push(r.url());
      if (r.method() !== "GET") posts.push(r.method());
    });
    async function open(kind, name, bytes) {
      await page.goto(base + "/forensics/#" + kind);
      await page.locator("#file").setInputFiles({
        name,
        mimeType: "application/octet-stream",
        buffer: Buffer.from(bytes),
      });
      await page.locator("#analyse").click();
      await page.waitForFunction(
        () =>
          document
            .getElementById("status")
            .textContent.startsWith("Analysis complete"),
        null,
        { timeout: 30000 },
      );
    }
    const harBytes = Buffer.from(JSON.stringify(harSample()));
    await open("har", "capture.har", harBytes);
    assert.equal(await page.locator("#rows tr").count(), 200);
    assert.doesNotMatch(
      await page.locator("#detail").innerText(),
      /secret-token|secret-cookie|secret-redirect|secret-referrer/,
    );
    assert.match(await page.locator("#detail").innerText(), /REDACTED/);
    assert.equal(await page.locator("#timings .phase").count(), 6);
    await page.locator("#rows button").nth(199).focus();
    await page.keyboard.press("ArrowDown");
    assert.match(await page.locator("#page").innerText(), /Page 2/);
    assert.match(
      await page.locator("#detail-title").innerText(),
      /Request 201/,
    );
    await page.locator("#view").selectOption("errors");
    assert.equal(await page.locator("#rows tr").count(), 1);
    assert.match(
      await page.locator("#detail").innerText(),
      /Request body hidden/,
    );
    await page.locator("#reveal").check();
    assert.match(await page.locator("#detail").innerText(), /secret-body/);
    await page.locator("#reveal").uncheck();
    const [safeDownload] = await Promise.all([
      page.waitForEvent("download"),
      page.locator("#export").click(),
    ]);
    const safe = await fs.readFile(await safeDownload.path(), "utf8");
    assert.doesNotMatch(
      safe,
      /secret-token|secret-cookie|secret-body|secret-redirect|secret-referrer|omitted response body/,
    );
    const parsed = JSON.parse(safe);
    assert.equal(parsed.sensitiveValuesIncluded, false);
    assert.equal(
      parsed.source.sha256,
      createHash("sha256").update(harBytes).digest("hex"),
    );
    await page.locator("#view").selectOption("all");
    await page.locator("#sort").selectOption("slow");
    assert.match(
      await page.locator("#detail-title").innerText(),
      /Request 205/,
    );
    await page.locator("#search").fill("/123?");
    assert.equal(await page.locator("#rows tr").count(), 1);
    await page.locator("#search").fill("");
    await page.screenshot({ path: "/tmp/har-analyser.png", fullPage: true });
    await page.setViewportSize({ width: 390, height: 844 });
    assert.equal(
      await page.evaluate(
        () => document.documentElement.scrollWidth <= innerWidth,
      ),
      true,
    );
    await page.setViewportSize({ width: 1440, height: 1000 });
    await open("lnk", "shortcut.lnk", lnkSample({ network: true }));
    assert.match(
      await page.locator("#detail").innerText(),
      /server.example.invalid/,
    );
    assert.match(await page.locator("#detail").innerText(), /--test/);
    assert.equal(await page.locator("#detail a").count(), 0);
    assert.equal(await page.locator("#list-options").isVisible(), false);
    await page.screenshot({ path: "/tmp/lnk-analyser.png", fullPage: true });
    await open("binary", "carrier.bin", binarySample);
    await page.locator("#view").selectOption("urls");
    assert.match(await page.locator("#rows").innerText(), /example.invalid/);
    assert.equal(await page.locator("#rows a").count(), 0);
    const [stringsDownload] = await Promise.all([
      page.waitForEvent("download"),
      page.locator("#strings-export").click(),
    ]);
    assert.match(
      await fs.readFile(await stringsDownload.path(), "utf8"),
      /0x7\tASCII\t/,
    );
    await page.locator("#view").selectOption("paths");
    assert.match(await page.locator("#rows").innerText(), /Tools/);
    await page.locator("#view").selectOption("carving");
    await page.locator("#search").fill("PNG");
    assert.equal(await page.locator("#rows tr").count(), 1);
    assert.equal(await page.locator("#extract").isVisible(), true);
    const [carved] = await Promise.all([
      page.waitForEvent("download"),
      page.locator("#extract").click(),
    ]);
    assert.deepEqual(
      await fs.readFile(await carved.path()),
      Buffer.from(pngSample),
    );
    await page.locator("#search").fill("PDF");
    assert.equal(await page.locator("#extract").isVisible(), false);
    assert.match(await page.locator("#detail").innerText(), /Candidate only/);
    await page.locator("#search").fill("");
    await page.screenshot({ path: "/tmp/binary-carving.png", fullPage: true });
    await page.setViewportSize({ width: 320, height: 700 });
    assert.equal(
      await page.evaluate(
        () => document.documentElement.scrollWidth <= innerWidth,
      ),
      true,
    );
    await page.locator("#clear").click();
    assert.equal(await page.locator("#detail").innerText(), "");
    assert.equal(await page.locator("#source").innerText(), "");
    assert.equal(await page.locator("#results").isVisible(), false);
    assert.equal(await page.evaluate(() => localStorage.length), 0);
    assert.deepEqual(await page.evaluate(() => caches.keys()), []);
    // Truncated inputs produce a useful error rather than stale previous results.
    await page.goto(base + "/forensics/#lnk");
    await page.locator("#file").setInputFiles({
      name: "invalid.lnk",
      mimeType: "application/octet-stream",
      buffer: Buffer.from("bad"),
    });
    await page.locator("#analyse").click();
    await page.waitForFunction(() =>
      document.getElementById("status").textContent.includes("Truncated"),
    );
    assert.equal(await page.locator("#results").isVisible(), false);
    const cancel = await context.newPage();
    await cancel.clock.install();
    await cancel.addInitScript(() => {
      window.stopped = 0;
      window.Worker = class {
        postMessage() {}
        terminate() {
          window.stopped++;
        }
      };
    });
    await cancel.goto(base + "/forensics/#binary");
    await cancel.locator("#file").setInputFiles({
      name: "wait.bin",
      mimeType: "application/octet-stream",
      buffer: Buffer.from("x"),
    });
    await cancel.locator("#analyse").click();
    await cancel.locator("#cancel").click();
    await cancel.clock.fastForward(46000);
    assert.match(await cancel.locator("#status").innerText(), /cancelled/);
    assert.equal(await cancel.evaluate(() => stopped), 1);
    await cancel.locator("#analyse").click();
    await cancel.clock.fastForward(46000);
    assert.match(await cancel.locator("#status").innerText(), /exceeded/);
    assert.equal(await cancel.evaluate(() => stopped), 2);
    assert.deepEqual(errors, []);
    assert.deepEqual(external, []);
    assert.deepEqual(posts, []);
    console.log(
      "PASS: HAR worker/filter/timeline/arrows/redaction/reveal/export, LNK inert metadata, binary strings and byte-exact PNG extraction, candidate-only refusal, SHA-256, clear/cancel/timeout, mobile, no external requests or persistence.",
    );
  } finally {
    await browser.close();
  }
})().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
