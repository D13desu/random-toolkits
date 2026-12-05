// Optional browser integration test: npm-installed Playwright plus a local HTTP server.
// BROWSER_TEST_URL=http://127.0.0.1:8765 node tests/Test-BrowserUI.cjs
const { chromium } = require('playwright');
const assert = require('node:assert/strict');
(async () => {
  const url = process.env.BROWSER_TEST_URL || 'http://127.0.0.1:8765';
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH || '/usr/bin/chromium', args: ['--no-sandbox'] });
  try {
    const page = await browser.newPage({ viewport: { width: 1440, height: 1100 } });
    const errors = [], external = [];
    page.on('pageerror', e => errors.push(e.message));
    page.on('request', request => { if (new URL(request.url()).origin !== new URL(url).origin) external.push(request.url()); });
    await page.goto(url);
    await page.locator('#input').fill('{"a":1}');
    await page.locator('#run').click();
    assert.equal(await page.locator('#output').inputValue(), '{\n  "a": 1\n}');
    await page.context().grantPermissions(['clipboard-read', 'clipboard-write']);
    await page.locator('#copy').click();
    assert.equal(await page.evaluate(() => navigator.clipboard.readText()), '{\n  "a": 1\n}');
    await page.locator('#input').fill('{bad'); await page.locator('#run').click();
    assert.equal(await page.locator('#status').getAttribute('data-error'), 'true');
    assert.equal(await page.locator('#output').inputValue(), '');
    await page.locator('[data-tool=diff]').click();
    await page.locator('#input').fill('one\ntwo'); await page.locator('#second').fill('one\nthree'); await page.locator('#run').click();
    assert.match(await page.locator('#output').inputValue(), /- two\n\+ three/);
    await page.locator('[data-tool=encoding]').click();
    await page.locator('#input').fill('España 😀'); await page.locator('#run').click();
    const encoded = await page.locator('#output').inputValue();
    await page.locator('#operation').selectOption('base64-decode'); await page.locator('#input').fill(encoded); await page.locator('#run').click();
    assert.equal(await page.locator('#output').inputValue(), 'España 😀');
    await page.locator('[data-tool=hash]').click();
    await page.locator('#file').setInputFiles({ name: 'abc.txt', mimeType: 'text/plain', buffer: Buffer.from('abc') });
    await page.locator('#expected').fill('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
    await page.locator('#run').click(); await page.waitForFunction(() => document.getElementById('status').textContent.startsWith('Match'));
    assert.match(await page.locator('#output').inputValue(), /^ba7816/);
    await page.locator('#expected').fill('0'.repeat(64)); await page.locator('#run').click();
    await page.waitForFunction(() => document.getElementById('status').textContent.startsWith('Mismatch'));
    await page.locator('[data-tool=cidr]').click();
    await page.locator('#input').fill('192.168.1.42/24'); await page.locator('#run').click();
    assert.match(await page.locator('#output').inputValue(), /192\.168\.1\.0\/24/);
    await page.locator('#clear').click(); assert.equal(await page.locator('#input').inputValue(), '');
    assert.equal(await page.locator('#output').inputValue(), '');
    await page.locator('[data-tool=json]').click();
    await page.screenshot({ path: '/tmp/browser-tools-desktop.png', fullPage: true });
    await page.setViewportSize({ width: 390, height: 844 });
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true, 'Mobile page overflows');
    await page.locator('[data-tool=cidr]').click();
    await page.locator('#input').fill('10.0.0.1/31'); await page.locator('#run').click();
    assert.match(await page.locator('#output').inputValue(), /10\.0\.0\.0 – 10\.0\.0\.1/);
    await page.screenshot({ path: '/tmp/browser-tools-mobile.png', fullPage: true });
    assert.deepEqual(errors, []); assert.deepEqual(external, []);
    console.log('PASS: All five tools, error handling, file match/mismatch, clear, mobile layout and no external requests.');
  } finally { await browser.close(); }
})().catch(error => { console.error(error); process.exitCode = 1; });
