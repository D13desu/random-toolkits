const { chromium } = require("playwright");
const assert = require("node:assert/strict");
(async () => {
  const { makeMsg } = await import("./fixtures/msg-sample.mjs");
  const browser = await chromium.launch({
    executablePath: "/usr/bin/chromium",
    args: ["--no-sandbox"],
  });
  try {
    const page = await browser.newPage();
    const errors = [],
      external = [];
    page.on("pageerror", (e) => errors.push(e.message));
    page.on("request", (r) => {
      if (!r.url().startsWith("http://127.0.0.1:8765")) external.push(r.url());
    });
    await page.goto("http://127.0.0.1:8765/eml/");
    await page
      .locator("#file")
      .setInputFiles({
        name: "sample.msg",
        mimeType: "application/vnd.ms-outlook",
        buffer: Buffer.from(makeMsg()),
      });
    await page.locator("#open").click();
    await page.waitForFunction(() =>
      document
        .querySelector("#status")
        .textContent.startsWith("Message analysed locally."),
    );
    assert.match(
      await page.locator("#identity").innerText(),
      /Synthetic MSG example/,
    );
    assert.match(
      await page.locator("#evidence-preservation").innerText(),
      /unavailable/i,
    );
    await page.locator("[data-panel=attachments]").click();
    await page
      .getByRole("button", { name: "Inspect message", exact: true })
      .nth(0)
      .click();
    await page.waitForFunction(() =>
      document
        .querySelector("#identity")
        .textContent.includes("Separate attached original"),
    );
    assert.match(await page.locator("#auth").innerText(), /fail/);
    await page.locator("#parent-message").click();
    await page.waitForFunction(() =>
      document
        .querySelector("#identity")
        .textContent.includes("Synthetic MSG example"),
    );
    await page.locator("[data-panel=attachments]").click();
    await page
      .getByRole("button", { name: "Inspect message", exact: true })
      .nth(1)
      .click();
    await page.waitForFunction(() =>
      document
        .querySelector("#identity")
        .textContent.includes("Embedded Outlook message"),
    );
    assert.match(
      await page.locator("#identity").innerText(),
      /No standalone byte stream/,
    );
    assert.deepEqual(errors, []);
    assert.deepEqual(external, []);
    console.log("MSG browser and nested-message navigation passed.");
  } finally {
    await browser.close();
  }
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
