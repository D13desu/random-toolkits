const { chromium } = require("playwright");
const assert = require("node:assert/strict");
const fs = require("node:fs/promises");
const { createHash } = require("node:crypto");
(async () => {
  const { default: init } =
    await import("../browser/node_modules/@sqlite.org/sqlite-wasm/dist/node.mjs");
  const { populateSample } = await import("./fixtures/sqlite-sample.mjs");
  const sqlite = await init(),
    bytes = populateSample(sqlite);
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
      posts = [],
      requests = [];
    page.on("pageerror", (e) => errors.push(e.message));
    page.on("request", (r) => {
      requests.push(r.url());
      if (new URL(r.url()).origin !== new URL(base).origin)
        external.push(r.url());
      if (r.method() !== "GET") posts.push(r.method());
    });
    await page.goto(base + "/sqlite/");
    assert.equal(
      requests.some((r) => r.includes("/vendor/sqlite3")),
      false,
    );
    await page
      .locator("#file")
      .setInputFiles({
        name: "sample.db",
        mimeType: "application/octet-stream",
        buffer: Buffer.from(bytes),
      });
    await page.locator("#open").click();
    await page.waitForFunction(
      () =>
        document
          .getElementById("status")
          .textContent.startsWith("Database opened"),
      null,
      { timeout: 30000 },
    );
    assert.match(await page.locator("#source").innerText(), /3.54.1/);
    assert.match(
      await page.locator("#source").innerText(),
      new RegExp(createHash("sha256").update(bytes).digest("hex")),
    );
    assert.match(await page.locator("#warnings").innerText(), /No WAL/);
    assert.equal(await page.locator("#object option").count(), 3);
    async function done() {
      await page.waitForFunction(
        () =>
          document.getElementById("status").textContent ===
          "Read-only query complete.",
      );
    }
    await page.locator("#object").selectOption("items");
    await done();
    assert.equal(await page.locator("#rows tr").count(), 100);
    assert.match(await page.locator("#schema").textContent(), /idx_items_name/);
    await page.locator("#next").click();
    await done();
    assert.match(await page.locator("#page").innerText(), /page 2/);
    await page.locator("#filter").fill("item-123");
    await page.locator("#browse").click();
    await done();
    assert.equal(await page.locator("#rows tr").count(), 1);
    assert.match(await page.locator("#rows").innerText(), /item-123/);
    await page.locator("#count").click();
    await page.waitForFunction(
      () => document.getElementById("row-count").textContent === "206 rows",
    );
    await page
      .locator("#sql")
      .fill(
        "SELECT id,name,data,note FROM items WHERE id=1 OR id=9223372036854775807 ORDER BY id",
      );
    await page.locator("#run").click();
    await done();
    assert.match(
      await page.locator("#rows").innerText(),
      /9223372036854775807/,
    );
    await page.locator("#rows tr").first().locator("button").nth(2).click();
    assert.match(await page.locator("#detail").innerText(), /0001ff/);
    const [blob] = await Promise.all([
      page.waitForEvent("download"),
      page.locator("#blob").click(),
    ]);
    assert.deepEqual(
      await fs.readFile(await blob.path()),
      Buffer.from([0, 1, 255]),
    );
    const [json] = await Promise.all([
      page.waitForEvent("download"),
      page.locator("#json").click(),
    ]);
    const exported = JSON.parse(await fs.readFile(await json.path(), "utf8"));
    assert.equal(exported.rows[1][0].value, "9223372036854775807");
    const [csv] = await Promise.all([
      page.waitForEvent("download"),
      page.locator("#csv").click(),
    ]);
    assert.match(await fs.readFile(await csv.path(), "utf8"), /'=SUM\(1,2\)/);
    await page.screenshot({ path: "/tmp/sqlite-viewer.png", fullPage: true });
    await page.setViewportSize({ width: 390, height: 844 });
    assert.equal(
      await page.evaluate(
        () => document.documentElement.scrollWidth <= innerWidth,
      ),
      true,
    );
    await page.setViewportSize({ width: 1440, height: 1000 });
    await page.locator("#sql").fill("DELETE FROM items");
    await page.locator("#run").click();
    await page.waitForFunction(() =>
      document.getElementById("status").textContent.includes("not authorized"),
    );
    assert.equal(await page.locator("#results").isVisible(), false);
    // Cancel a genuinely long-running aggregate and restore an independent snapshot.
    await page
      .locator("#sql")
      .fill(
        "WITH RECURSIVE t(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM t) SELECT sum(x) FROM t",
      );
    await page.locator("#run").click();
    await page.locator("#cancel").click();
    await page.waitForFunction(
      () =>
        document
          .getElementById("status")
          .textContent.startsWith("Query cancelled."),
      null,
      { timeout: 30000 },
    );
    assert.equal(await page.locator("#database").isVisible(), true);
    await page.locator("#clear").click();
    assert.equal(await page.locator("#source").innerText(), "");
    assert.equal(await page.locator("#detail").innerText(), "");
    assert.equal(await page.evaluate(() => localStorage.length), 0);
    assert.deepEqual(await page.evaluate(() => caches.keys()), []);
    // A native WAL fixture must expose the committed rows absent from the main file.
    await page
      .locator("#file")
      .setInputFiles(
        require("node:path").join(__dirname, "fixtures/sqlite/snapshot.db"),
      );
    await page
      .locator("#wal")
      .setInputFiles(
        require("node:path").join(__dirname, "fixtures/sqlite/snapshot.db-wal"),
      );
    await page.locator("#open").click();
    await page.waitForFunction(
      () =>
        document
          .getElementById("status")
          .textContent.startsWith("Database opened"),
      null,
      { timeout: 30000 },
    );
    await page.locator("#browse").click();
    await done();
    assert.equal(await page.locator("#rows tr").count(), 3);
    assert.match(await page.locator("#rows").innerText(), /committed in WAL/);
    assert.deepEqual(errors, []);
    assert.deepEqual(external, []);
    assert.deepEqual(posts, []);
    console.log(
      "PASS: SQLite lazy engine/worker, tables and schema, pagination/filter/count, exact integers, BLOB/CSV/JSON downloads, readonly rejection, real cancellation/reopen, WAL recovery, clear, mobile, no external requests or storage.",
    );
  } finally {
    await browser.close();
  }
})().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
