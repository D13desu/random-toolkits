// Run against a local HTTP server with Playwright/Chromium installed.
const { chromium } = require('playwright');
const assert = require('node:assert/strict');
// Seed large fixtures as a paste-equivalent input event, avoiding keyboard-protocol limits.
const fill = (page, selector, value) => page.locator(selector).evaluate((element, value) => { element.value = value; element.dispatchEvent(new Event('input', { bubbles: true })); }, value);
(async () => {
  const url = process.env.BROWSER_TEST_URL || 'http://127.0.0.1:8765';
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH || '/usr/bin/chromium', args: ['--no-sandbox'] });
  try {
    const page = await browser.newPage();
    const errors = [], external = [];
    page.on('pageerror', error => errors.push(error.message));
    page.on('request', request => { if (new URL(request.url()).origin !== new URL(url).origin) external.push(request.url()); });
    await page.goto(url + '/#diff');
    const original = Array.from({ length: 20000 }, (_, i) => `config${i}=original`);
    await fill(page, '#input', original.join('\n'));
    original[10000] = 'config10000=updated'; original.push('new-setting=true');
    await fill(page, '#second', original.join('\n')); await page.locator('#run').click();
    await page.waitForFunction(() => document.getElementById('status').textContent === '2 added · 1 removed');
    assert.match(await page.locator('#output').inputValue(), /- config10000=original\n\+ config10000=updated/);
    assert.equal(await page.locator('#cancel-diff').isVisible(), false);
    const before = Array.from({ length: 30000 }, (_, i) => `old-${i}`).join('\n');
    const after = Array.from({ length: 30000 }, (_, i) => `new-${i}`).join('\n');
    await fill(page, '#input', before); await fill(page, '#second', after);
    await page.evaluate(() => { window.beats = 0; window.beatTimer = setInterval(() => window.beats++, 20); });
    await page.locator('#run').click(); await page.waitForTimeout(250);
    assert.ok(await page.evaluate(() => window.beats >= 3), 'UI heartbeat stalled during diff');
    assert.equal(await page.locator('#cancel-diff').isVisible(), true);
    await page.locator('#cancel-diff').click();
    await page.waitForFunction(() => document.getElementById('status').textContent === 'Comparison canceled.');
    assert.equal(await page.locator('#output').inputValue(), '');
    await page.locator('#run').click(); await page.locator('#clear').click();
    assert.equal(await page.locator('#input').inputValue(), ''); assert.equal(await page.locator('#status').innerText(), '');
    // Editing input terminates pending work; a fresh run must not receive stale output.
    await fill(page, '#input', before); await fill(page, '#second', after); await page.locator('#run').click();
    await fill(page, '#input', 'one'); await fill(page, '#second', 'two'); await page.locator('#run').click();
    await page.waitForFunction(() => document.getElementById('status').textContent === '1 added · 1 removed');
    assert.equal(await page.locator('#output').inputValue(), '- one\n+ two');
    await fill(page, '#input', 'é'.repeat(1024 * 1024 + 1)); await page.locator('#run').click();
    await page.waitForFunction(() => document.getElementById('status').textContent.includes('2 MiB'));
    assert.equal(await page.locator('#output').inputValue(), '');
    // An adversarial comparison must stop, with the page still responsive.
    await fill(page, '#input', before); await fill(page, '#second', after); await page.locator('#run').click();
    await page.waitForFunction(() => document.getElementById('status').textContent.includes('processing-time limit'), null, { timeout: 15000 });
    assert.equal(await page.locator('#output').inputValue(), ''); assert.equal(await page.locator('#run').isEnabled(), true);
    await page.locator('#run').click(); await page.locator('[data-tool=json]').click();
    assert.equal(await page.locator('#cancel-diff').isVisible(), false); assert.equal(await page.locator('#status').innerText(), '');
    await page.evaluate(() => clearInterval(window.beatTimer));
    assert.deepEqual(errors, []); assert.deepEqual(external, []);
    console.log('PASS: 20,000-line comparison, responsive heartbeat, cancel/clear/edit/restart, byte limits, real timeout, and tool switching.');
    const unsupported = await browser.newPage();
    await unsupported.addInitScript(() => { window.Worker = undefined; }); await unsupported.goto(url + '/#diff');
    await unsupported.locator('#input').fill('a'); await unsupported.locator('#second').fill('b'); await unsupported.locator('#run').click();
    assert.match(await unsupported.locator('#status').innerText(), /Worker support/);
    console.log('PASS: Unsupported browsers report a clear error without blocking the main thread.');
  } finally { await browser.close(); }
})().catch(error => { console.error(error.name + ': ' + error.message.split('\n')[0]); process.exitCode = 1; });
