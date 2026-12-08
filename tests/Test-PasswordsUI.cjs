const { chromium } = require("playwright");
const assert = require("node:assert/strict");
(async () => {
  const b = await chromium.launch({
    executablePath: "/usr/bin/chromium",
    args: ["--no-sandbox"],
  });
  try {
    const context = await b.newContext({
      permissions: ["clipboard-read", "clipboard-write"],
    });
    const p = await context.newPage(),
      errors = [],
      external = [];
    p.on("pageerror", (e) => errors.push(e.message));
    p.on("request", (r) => {
      if (!r.url().startsWith("http://127.0.0.1:8765")) external.push(r.url());
    });
    await p.goto("http://127.0.0.1:8765/password/");
    await p.locator("summary").click();
    await p.locator("#add").click();
    await p.locator("[data-field=text]").fill("string");
    await p.locator("[data-field=mode]").selectOption("position");
    await p.locator("[data-field=position]").fill("3");
    await p.locator("#length").fill("20");
    await p.locator("#required").fill("007");
    await p.locator("#template").fill("!potato<marker>123");
    assert.equal(await p.locator("#output-title").innerText(), "Your password");
    assert.equal(await p.locator("#template").count(), 1);
    assert.equal(await p.locator("#count").count(), 0);
    assert.equal(await p.locator('[id^="min-"]').count(), 0);
    assert.equal(await p.locator("#symbols").isChecked(), false);
    assert.ok(
      await p.evaluate(() =>
        document
          .querySelector(".output-panel")
          .contains(document.querySelector("#classes")),
      ),
    );
    await p.locator("#generate").click();
    assert.equal(await p.locator(".password-row").count(), 1);
    const value = await p.locator(".password-row input").first().inputValue();
    assert.ok(
      await p.evaluate(
        () =>
          document.querySelector("#results").getBoundingClientRect().top <
          document.querySelector("#rules").getBoundingClientRect().top,
      ),
    );
    assert.equal(value.slice(9, 15), "string");
    assert.ok([...value].filter((c) => c === "0").length >= 2);
    assert.equal(
      await p.locator(".password-row input").first().getAttribute("type"),
      "text",
    );
    await p.locator("#copy-password").click();
    assert.equal(await p.evaluate(() => navigator.clipboard.readText()), value);
    assert.equal(await p.locator("#visible").count(), 0);
    assert.equal(
      await p.locator(".password-row input").first().getAttribute("type"),
      "text",
    );
    await p.locator("#edit-template").click();
    assert.equal(
      await p.locator("#template").inputValue(),
      "!potato<marker>123",
    );
    assert.equal(await p.locator("#copy-password").isDisabled(), true);
    await p.locator("#generate").click();
    assert.ok(
      (await p.locator("#template").inputValue()).startsWith("!potato"),
    );
    await p.locator("#generate").click();
    assert.ok((await p.locator("#template").inputValue()).endsWith("123"));
    await p.locator("#digits").uncheck();
    assert.equal(await p.locator("#copy-password").isDisabled(), true);
    await p.locator("#digits").check();
    await p.locator("#exclude").fill("s");
    assert.equal(await p.locator("#copy-password").isDisabled(), true);
    await p.locator("#generate").click();
    assert.match(
      await p.locator("#status").innerText(),
      /disabled or excluded/,
    );
    await p.locator("#clear").click();
    assert.equal(await p.locator("#fixed").textContent(), "");
    assert.equal(await p.locator("#required").inputValue(), "");
    assert.equal(await p.locator("#exclude").inputValue(), "/@&%$");
    assert.equal(await p.locator("#template").inputValue(), "<marker>");
    assert.equal(await p.locator("#length").inputValue(), "4");
    assert.equal(await p.locator("#digits").isChecked(), true);
    assert.equal(await p.locator(".password-row").count(), 1);
    await p.setViewportSize({ width: 390, height: 844 });
    await p.locator("#add").click();
    assert.ok(
      await p.evaluate(
        () => document.documentElement.scrollWidth <= innerWidth,
      ),
    );
    assert.equal(
      await p.evaluate(() => localStorage.length + sessionStorage.length),
      0,
    );
    assert.deepEqual(errors, []);
    assert.deepEqual(external, []);
    console.log(
      "PASS: password rules, visible output, exact clipboard, invalidation, errors, reset, mobile and no external requests/storage.",
    );
  } finally {
    await b.close();
  }
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
