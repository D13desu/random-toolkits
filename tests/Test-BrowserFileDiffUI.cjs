// Real local 50 MiB fixtures; requires a local HTTP server and Playwright/Chromium.
const { chromium } = require('playwright');
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const os = require('node:os');
const path = require('node:path');
(async () => {
  const url = process.env.BROWSER_TEST_URL || 'http://127.0.0.1:8765';
  const folder = await fs.mkdtemp(path.join(os.tmpdir(), 'd0xd-file-diff-'));
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH || '/usr/bin/chromium', args: ['--no-sandbox'] });
  try {
    const before = path.join(folder, 'before.log'), after = path.join(folder, 'after.log');
    const bytes = Buffer.alloc(50 * 1024 * 1024, 97), changedLine = 200000;
    for (let i = 0; i < bytes.length / 128; i++) { bytes.write(String(i).padStart(8, '0'), i * 128, 'ascii'); bytes[i * 128 + 127] = 10; }
    await fs.writeFile(before, bytes); bytes[changedLine * 128 + 9] = 98; await fs.writeFile(after, bytes);
    const page = await browser.newPage({ viewport: { width: 1440, height: 1100 }, acceptDownloads: true });
    const errors = [], external = [];
    page.on('pageerror', error => errors.push(error.message));
    page.on('request', request => { if (new URL(request.url()).origin !== new URL(url).origin) external.push(request.url()); });
    await page.goto(url + '/#diff'); await page.locator('#diff-source').selectOption('files');
    await page.locator('#diff-before-file').setInputFiles(before); await page.locator('#diff-after-file').setInputFiles(after);
    await page.evaluate(() => { window.beats = 0; window.beatTimer = setInterval(() => window.beats++, 20); });
    await page.locator('#run').click();
    await page.waitForFunction(() => document.getElementById('status').textContent.includes('1 added · 1 removed'), null, { timeout: 65000 });
    await page.waitForFunction(() => document.querySelectorAll('.file-diff-row').length > 0);
    assert.ok(await page.evaluate(() => beats > 2), 'Main thread was blocked');
    assert.ok(await page.locator('.file-diff-row').count() <= 60, 'Too many DOM rows');
    assert.equal(await page.locator('#output').isVisible(), false);
    assert.equal(await page.locator('#output').inputValue(), '');
    await page.locator(`[data-row="${changedLine + 1}"][data-kind=removed]`).waitFor();
    await page.locator('#file-row').fill(String(changedLine + 1)); await page.locator('#file-go').click();
    await page.locator(`[data-row="${changedLine + 1}"][data-kind=removed]`).waitFor();
    await page.locator(`[data-row="${changedLine + 2}"][data-kind=added]`).waitFor();
    assert.match(await page.locator('#file-page').innerText(), /Page 21\//);
    await page.screenshot({ path: '/tmp/browser-large-diff-desktop.png', fullPage: true });
    const total = 409602;
    await page.locator('#file-row').fill(String(total)); await page.locator('#file-go').click();
    await page.locator(`[data-row="${total}"]`).waitFor();
    assert.ok(await page.locator('.file-diff-row').count() <= 60);
    const [download] = await Promise.all([page.waitForEvent('download'), page.locator('#file-export').click()]);
    const downloadPath = await download.path(); assert.ok((await fs.stat(downloadPath)).size > 50 * 1024 * 1024);
    const handle = await fs.open(downloadPath, 'r');
    try { const prefix = Buffer.alloc(5); await handle.read(prefix, 0, 5, 0); assert.equal(prefix.toString(), '  000'); }
    finally { await handle.close(); }
    await page.setViewportSize({ width: 390, height: 844 });
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true, 'Mobile overflow');
    await page.screenshot({ path: '/tmp/browser-large-diff-mobile.png', fullPage: true });
    // Input changes release the retained result worker; mode changes cancel in-progress reads.
    await page.locator('#run').click(); await page.locator('#cancel-diff').click();
    await page.waitForFunction(() => document.getElementById('status').textContent === 'Comparison canceled.');
    assert.equal(await page.locator('#file-result').isVisible(), false);
    await page.locator('#run').click(); await page.locator('#diff-source').selectOption('text');
    assert.equal(await page.locator('#file-result').isVisible(), false);
    await page.locator('#input').fill('one'); await page.locator('#second').fill('two'); await page.locator('#run').click();
    await page.waitForFunction(() => document.getElementById('status').textContent === '1 added · 1 removed');
    await page.locator('#diff-source').selectOption('files');
    await page.locator('#diff-before-file').setInputFiles({ name: 'binary.bin', mimeType: 'application/octet-stream', buffer: Buffer.from([0]) });
    await page.locator('#run').click(); await page.waitForFunction(() => document.getElementById('status').textContent.includes('binary'));
    assert.equal(await page.locator('#file-result').isVisible(), false);
    await page.locator('#clear').click();
    assert.equal(await page.locator('#diff-before-file').evaluate(element => element.files.length), 0);
    assert.equal(await page.locator('#diff-after-file').evaluate(element => element.files.length), 0);
    await page.evaluate(() => clearInterval(window.beatTimer));
    assert.deepEqual(errors, []); assert.deepEqual(external, []);
    console.log('PASS: Two real 50 MiB files, responsive processing, bounded DOM, distant rows, full export, cancel/mode switch, binary errors and mobile layout.');
  } finally { await browser.close(); await fs.rm(folder, { recursive: true, force: true }); }
})().catch(error => { console.error(error.name + ': ' + error.message.split('\n')[0]); process.exitCode = 1; });
