const { chromium } = require("playwright");
const assert = require("node:assert/strict");
const fs = require("node:fs/promises");
(async () => {
  const { investigationBytes } =
    await import("./fixtures/eml-investigation.mjs");
  const base = process.env.BROWSER_TEST_URL || "http://127.0.0.1:8765";
  const browser = await chromium.launch({
    executablePath: process.env.CHROMIUM_PATH || "/usr/bin/chromium",
    args: ["--no-sandbox"],
  });
  try {
    const context = await browser.newContext({
        viewport: { width: 1440, height: 1000 },
        acceptDownloads: true,
        permissions: ["clipboard-read", "clipboard-write"],
      }),
      page = await context.newPage(),
      errors = [],
      external = [],
      posts = [];
    let popups = 0;
    page.on("pageerror", (e) => errors.push(e.message));
    page.on("popup", () => popups++);
    page.on("request", (r) => {
      if (new URL(r.url()).origin !== new URL(base).origin)
        external.push(r.url());
      if (r.method() !== "GET") posts.push(r.method());
    });
    await page.goto(base + "/eml/");
    await page
      .locator("#file")
      .setInputFiles({
        name: "synthetic-forward.eml",
        mimeType: "message/rfc822",
        buffer: Buffer.from(investigationBytes),
      });
    await page.locator("#open").click();
    await page.waitForFunction(() =>
      document
        .getElementById("status")
        .textContent.startsWith("Message analysed locally."),
    );
    assert.match(
      await page.locator("#auth-scope").innerText(),
      /do not authenticate the original/,
    );
    assert.equal(await page.locator("#forwards article").count(), 1);
    assert.match(await page.locator("#unicode-names").innerText(), /Pоrtаl/);
    assert.equal(
      await page.locator('#unicode-names mark[title^="U+043E"]').count(),
      1,
    );
    assert.equal(await page.locator("#link-comparisons tr").count(), 2);
    assert.match(
      await page.locator("#identity-comparisons").innerText(),
      /unrelated.invalid/,
    );
    assert.match(await page.locator("#auth").innerText(), /pass/);
    await page
      .locator("#findings article")
      .filter({ hasText: "Displayed URL differs from its destination" })
      .first()
      .getByRole("button", { name: "Part 1.2", exact: true })
      .click();
    assert.equal(await page.locator("#panel-content").isVisible(), true);
    assert.equal(await page.locator("#body-part").inputValue(), "1.2");
    assert.match(
      await page.locator("#body").innerText(),
      /href="https:\/\/brand.outside.invalid/,
    );
    assert.match(
      await page.locator("#evidence-note").innerText(),
      /brand.invalid\/clients/,
    );
    assert.equal(await page.locator("#body a").count(), 0);
    await page.locator("[data-panel=summary]").click();
    await page
      .locator("#identity-comparisons")
      .getByRole("button", { name: "From · header-1", exact: true })
      .first()
      .click();
    assert.equal(await page.locator("#panel-headers").isVisible(), true);
    assert.equal(await page.locator("#headers tr").count(), 1);
    assert.match(
      await page.locator("#headers").innerText(),
      /forwarder@client.invalid/,
    );
    await page.locator("#header-search").fill("Received");
    assert.equal(await page.locator("#headers tr").count(), 2);
    await page.locator("[data-panel=routing]").click();
    assert.doesNotMatch(
      await page.locator("#hops").innerText(),
      /12\.02\.06\.42/,
    );
    assert.match(await page.locator("#hops").innerText(), /192\.0\.2\.42/);
    assert.match(await page.locator("#hops").innerText(), /2001:db8::42/);
    await page.locator("[data-panel=links]").click();
    assert.equal(await page.locator("#links tr").count(), 2);
    assert.match(await page.locator("#links").innerText(), /2 occurrences/);
    await page.locator("#reference-kind").selectOption("mentions");
    assert.equal(await page.locator("#links tr").count(), 2);
    assert.doesNotMatch(
      await page.locator("#links").innerText(),
      /brand.outside.invalid/,
    );
    await page.locator("#reference-kind").selectOption("all");
    assert.equal(await page.locator("#links tr").count(), 4);
    assert.equal(await page.locator("#links a").count(), 0);
    await page.locator("#copy-summary").click();
    const summary = await page.evaluate(() => navigator.clipboard.readText());
    assert.match(summary, /Quoted sender/);
    assert.match(summary, /Outer From/);
    assert.match(summary, /MIME part 1.2/);
    assert.doesNotMatch(summary, /https?:\/\//i);
    const [download] = await Promise.all([
      page.waitForEvent("download"),
      page.locator("#export-indicators").click(),
    ]);
    const exported = JSON.parse(
      await fs.readFile(await download.path(), "utf8"),
    );
    assert.equal(
      exported.indicators.filter(
        (i) => i.value === "hxxps://brand[.]outside[.]invalid/path?ref=example",
      ).length,
      1,
    );
    assert.doesNotMatch(JSON.stringify(exported), /https?:\/\//i);
    assert.ok(exported.indicators.every((i) => i.sources.length));
    await page.locator("[data-panel=summary]").click();
    await page.screenshot({
      path: "/tmp/eml-investigation.png",
      fullPage: true,
    });
    await page.setViewportSize({ width: 390, height: 844 });
    assert.equal(
      await page.evaluate(
        () => document.documentElement.scrollWidth <= innerWidth,
      ),
      true,
    );
    await page.setViewportSize({ width: 320, height: 700 });
    assert.equal(
      await page.evaluate(
        () => document.documentElement.scrollWidth <= innerWidth,
      ),
      true,
    );
    await page.locator("#clear").click();
    for (const id of [
      "findings",
      "forwards",
      "unicode-names",
      "auth-scope",
      "link-comparisons",
      "evidence-note",
    ])
      assert.equal(await page.locator("#" + id).textContent(), "");
    assert.equal(await page.evaluate(() => localStorage.length), 0);
    assert.deepEqual(await page.evaluate(() => caches.keys()), []);
    assert.deepEqual(errors, []);
    assert.deepEqual(external, []);
    assert.deepEqual(posts, []);
    assert.equal(popups, 0);
    console.log(
      "PASS: forward/auth scope, Unicode highlights, link and identity comparisons, evidence navigation, deduplicated reference categories, fixed routing IPs, defanged summary/indicator downloads, mobile, clear and no external requests/storage.",
    );
  } finally {
    await browser.close();
  }
})().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
