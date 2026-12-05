// Optional browser integration: serve the repository and run with Playwright.
const { chromium } = require('playwright');
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const os = require('node:os');
const path = require('node:path');
(async () => {
  const directory = await fs.mkdtemp(path.join(os.tmpdir(), 'editor-100mib-'));
  const source = path.join(directory, 'large.json');
  // Exactly 100 MiB, many modest lines, and a filename that normally enables parsing.
  const block = Buffer.from('0123456789abcdef'.repeat(63) + '0123456789abcde\n');
  const file = await fs.open(source, 'w');
  for (let i = 0; i < 100 * 1024; i++) await file.write(block);
  await file.close();
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH || '/usr/bin/chromium', args: ['--no-sandbox'] });
  try {
    const page = await browser.newPage();
    const errors = []; page.on('pageerror', e => errors.push(e.message));
    await page.addInitScript(() => {
      window.showOpenFilePicker = undefined;
      window.saved = null;
      window.showSaveFilePicker = async () => ({ name: 'copy.json', createWritable: async () => ({
        write: async bytes => { window.saved = { size: bytes.length, head: new TextDecoder().decode(bytes.subarray(0, 20)), tail: new TextDecoder().decode(bytes.subarray(-20)), hash: Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', bytes))).map(b => b.toString(16).padStart(2, '0')).join('') }; },
        close: async () => {}, abort: async () => {}
      }) });
    });
    await page.goto((process.env.BROWSER_TEST_URL || 'http://127.0.0.1:8765') + '/editor/');
    await page.locator('#file-input').setInputFiles(source);
    await page.waitForFunction(() => document.getElementById('filename').value === 'large.json', null, { timeout: 120000 });
    assert.match(await page.locator('#document-info').innerText(), /Plain text \(large document\)/);
    assert.equal(await page.locator('#wrap').isDisabled(), true);
    assert.equal(await page.locator('#language').isDisabled(), true);
    await page.locator('.cm-content').focus();
    await page.keyboard.press('Control+Home'); await page.keyboard.type('EDIT');
    await page.locator('#undo').click(); await page.locator('#redo').click();
    await page.locator('#save-as').click();
    await page.waitForFunction(() => document.getElementById('message').textContent === 'Saved copy.json.', null, { timeout: 120000 });
    const saved = await page.evaluate(() => saved);
    assert.equal(saved.size, 100 * 1024 * 1024 + 4);
    assert.ok(saved.head.startsWith('EDIT0123456789abcdef'));
    assert.ok(saved.tail.endsWith('0123456789abcde\n'));
    const hash = require('node:crypto').createHash('sha256'); hash.update('EDIT');
    for (let i = 0; i < 100 * 1024; i++) hash.update(block);
    assert.equal(saved.hash, hash.digest('hex'));
    assert.equal(await page.locator('#save-state').innerText(), 'No unsaved changes');
    // Reject oversized input before it is read, and retain the current document.
    const oversized = path.join(directory, 'too-big.txt');
    const oversizedFile = await fs.open(oversized, 'w');
    await oversizedFile.truncate(100 * 1024 * 1024 + 1); await oversizedFile.close();
    await page.locator('#file-input').setInputFiles(oversized);
    await page.waitForFunction(() => document.getElementById('message').textContent.includes('up to 100 MiB'));
    assert.equal(await page.locator('#filename').inputValue(), 'copy.json');
    assert.deepEqual(errors, []);
    console.log('PASS: 100 MiB open, plain-text rendering, edit, undo/redo, byte-exact Save As, oversized rejection.');
  } finally { await browser.close(); await fs.rm(directory, { recursive: true, force: true }); }
})().catch(error => { console.error(error); process.exitCode = 1; });
