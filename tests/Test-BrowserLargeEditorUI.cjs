// Real 1 GiB UTF-8 source, paged editing, and a native browser-filesystem destination.
// Permission pickers are mocked; no user file is overwritten.
const { chromium } = require('playwright');
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const os = require('node:os');
const path = require('node:path');
(async () => {
  const url = process.env.BROWSER_TEST_URL || 'http://127.0.0.1:8765';
  const folder = await fs.mkdtemp(path.join(os.tmpdir(), 'd0xd-gig-editor-'));
  const browser = await chromium.launchPersistentContext(path.join(folder, 'profile'), { executablePath: process.env.CHROMIUM_PATH || '/usr/bin/chromium', args: ['--no-sandbox'], viewport: { width: 1440, height: 1000 } });
  try {
    const sourcePath = path.join(folder, 'source.log'), file = await fs.open(sourcePath, 'w');
    const block = Buffer.alloc(1024 * 1024, 97);
    for (let i = 126; i < block.length; i += 128) { block[i] = 13; block[i + 1] = 10; }
    block[254] = 97; // Include a lone LF so byte-aware undo must retain mixed endings.
    try { for (let i = 0; i < 1024; i++) await file.write(block); } finally { await file.close(); }
    const page = await browser.newPage();
    const errors = [], external = [];
    page.on('pageerror', error => errors.push(error.message));
    page.on('request', request => { if (new URL(request.url()).origin !== new URL(url).origin) external.push(request.url()); });
    await page.addInitScript(() => {
      window.sameSource = false; window.failWrite = false; window.slowWrite = false;
      window.sourceHandle = { name: 'source.log', getFile: async () => window.sourceFile };
      window.showOpenFilePicker = async () => [window.sourceHandle];
      window.showSaveFilePicker = async () => {
        const root = await navigator.storage.getDirectory();
        window.outputHandle = await root.getFileHandle('edited-copy.log', { create: true });
        return {
          name: 'edited-copy.log', isSameEntry: async handle => window.sameSource && handle === window.sourceHandle,
          createWritable: async () => {
            window.written = 0; window.maxWrite = 0;
            const writable = await window.outputHandle.createWritable();
            return {
              write: async bytes => { if (window.failWrite) throw new Error('Disk full (test)'); window.written += bytes.length; window.maxWrite = Math.max(window.maxWrite, bytes.length); if (window.slowWrite) await new Promise(resolve => setTimeout(resolve, 10)); await writable.write(bytes); },
              close: async () => writable.close(), abort: async () => writable.abort()
            };
          }
        };
      };
    });
    await page.goto(url + '/editor/large/');
    await page.evaluate(() => { const input = document.createElement('input'); input.type = 'file'; input.id = 'fixture-file'; input.hidden = true; document.body.append(input); });
    await page.locator('#fixture-file').setInputFiles(sourcePath);
    await page.evaluate(() => { window.sourceFile = document.getElementById('fixture-file').files[0]; });
    await page.locator('#large-open').click();
    await page.waitForFunction(() => document.getElementById('large-file-info').textContent.includes('1024.00 MiB'));
    const content = page.locator('.cm-content');
    const replacePage = async text => { await content.focus(); await page.keyboard.press('Control+a'); await page.keyboard.insertText(text); };
    await replacePage('FIRST\n');
    assert.match(await page.locator('#large-dirty').innerText(), /Unsaved/);
    await page.locator('#large-undo').click(); assert.equal(await page.locator('#large-dirty').innerText(), 'No unsaved changes');
    await page.locator('#large-redo').click(); assert.match(await page.locator('#large-dirty').innerText(), /Unsaved/);
    await page.locator('#large-page').fill('4096'); await page.locator('#large-go').click();
    await page.waitForFunction(() => document.getElementById('large-range').textContent.includes('1073479680'));
    await replacePage('LAST\n');
    await page.locator('#large-page').fill('1'); await page.locator('#large-go').click();
    await page.waitForFunction(() => document.getElementById('large-range').textContent.includes('bytes 0–'));
    assert.equal((await page.locator('.cm-line').allTextContents()).join('\n'), 'FIRST\n');
    await page.evaluate(() => { window.beats = 0; window.beatTimer = setInterval(() => window.beats++, 20); });
    await page.locator('#large-save').click();
    await page.waitForFunction(() => document.getElementById('large-message').textContent.startsWith('Saved edited-copy.log') || document.getElementById('large-message').dataset.error === 'true', null, { timeout: 180000 });
    assert.match(await page.locator('#large-message').innerText(), /^Saved edited-copy.log/, 'Native save failed');
    const expectedSize = 1024 ** 3 - 2 * 256 * 1024 + 7 + 6; // FIRST/LAST with CRLF.
    const output = await page.evaluate(async () => { const file = await outputHandle.getFile(); return { size: file.size, head: await file.slice(0, 7).text(), tail: await file.slice(-6).text(), max: maxWrite, written, beats }; });
    assert.equal(output.size, expectedSize); assert.equal(output.written, expectedSize);
    assert.equal(output.head, 'FIRST\r\n'); assert.equal(output.tail, 'LAST\r\n'); assert.ok(output.max <= 1024 * 1024); assert.ok(output.beats > 3);
    assert.equal((await fs.stat(sourcePath)).size, 1024 ** 3);
    assert.equal(await page.locator('#large-dirty').innerText(), 'No unsaved changes');
    await page.screenshot({ path: '/tmp/browser-gig-editor-desktop.png', fullPage: true });
    await replacePage('UNSAVED\n');
    await page.evaluate(() => { sameSource = true; }); await page.locator('#large-save').click();
    await page.waitForFunction(() => document.getElementById('large-message').textContent.includes('different destination'));
    assert.match(await page.locator('#large-dirty').innerText(), /Unsaved/);
    await page.evaluate(() => { sameSource = false; slowWrite = true; }); await page.locator('#large-save').click();
    await page.locator('#large-cancel').waitFor({ state: 'visible' }); await page.locator('#large-cancel').click();
    await page.waitForFunction(() => document.getElementById('large-message').textContent.startsWith('Save canceled.'));
    assert.match(await page.locator('#large-dirty').innerText(), /Unsaved/);
    assert.equal(await page.evaluate(async () => (await outputHandle.getFile()).size), expectedSize, 'Canceled save changed the previous destination');
    await page.evaluate(() => { slowWrite = false; failWrite = true; }); await page.locator('#large-save').click();
    await page.waitForFunction(() => document.getElementById('large-message').textContent.includes('Disk full'));
    assert.match(await page.locator('#large-dirty').innerText(), /Unsaved/);
    await page.evaluate(() => clearInterval(beatTimer));
    assert.deepEqual(errors, []); assert.deepEqual(external, []);
    const unsupported = await browser.newPage(); await unsupported.setViewportSize({ width: 390, height: 844 });
    await unsupported.addInitScript(() => { window.showSaveFilePicker = undefined; }); await unsupported.goto(url + '/editor/large/');
    assert.equal(await unsupported.locator('#large-open').isDisabled(), true);
    assert.match(await unsupported.locator('#large-message').innerText(), /desktop Chrome\/Edge/);
    assert.equal(await unsupported.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true, 'Mobile overflow');
    console.log('PASS: Real 1 GiB source, distant-page edits, native streamed save, bounded writes, responsive UI, source protection, cancel/failure and unsupported browsers.');
  } finally { await browser.close(); await fs.rm(folder, { recursive: true, force: true }); }
})().catch(error => { console.error(error.name + ': ' + error.message.split('\n')[0]); console.error(error.stack?.split('\n').find(line => line.includes('Test-BrowserLargeEditorUI.cjs')) || ''); if ('actual' in error) console.error({ actual: String(error.actual).slice(0, 300), expected: String(error.expected).slice(0, 300) }); process.exitCode = 1; });
