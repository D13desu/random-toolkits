// Optional integration test. Serve the repository, then run with Playwright installed.
const { chromium } = require('playwright');
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const readDoc = async page => (await page.locator('.cm-line').allTextContents()).join('\n');
(async () => {
  const { encodeFile } = await import('../editor/src/files.mjs');
  const base = process.env.BROWSER_TEST_URL || 'http://127.0.0.1:8765';
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH || '/usr/bin/chromium', args: ['--no-sandbox'] });
  const errors = [], external = [];
  try {
    const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, acceptDownloads: true });
    const page = await context.newPage();
    page.on('pageerror', e => errors.push(e.message));
    page.on('request', request => { if (new URL(request.url()).origin !== new URL(base).origin) external.push(request.url()); });
    await page.addInitScript(() => {
      Object.defineProperty(window, 'showOpenFilePicker', { value: undefined, configurable: true });
      Object.defineProperty(window, 'showSaveFilePicker', { value: undefined, configurable: true });
    });
    await page.goto(base + '/editor/');
    const content = page.locator('.cm-content');
    await content.waitFor();
    await content.fill('user1\nuser2');
    assert.match(await page.locator('#save-state').innerText(), /Unsaved/);
    await page.locator('#filename').fill('script.ps1'); await page.locator('#filename').press('Tab');
    assert.match(await page.locator('#document-info').innerText(), /PowerShell/);
    assert.equal(await page.evaluate(() => localStorage.getItem('d0xd-editor-drafts-v1')), null);
    await page.locator('#new').click(); await content.fill('second document');
    await page.locator('#undo').click(); assert.equal(await readDoc(page), '');
    await page.locator('#redo').click(); assert.equal(await readDoc(page), 'second document');
    await page.getByRole('tab', { name: /script.ps1/ }).click();
    assert.equal(await readDoc(page), 'user1\nuser2');
    await content.focus(); await page.keyboard.press('Control+h');
    assert.equal(await page.locator('input[name=replace]').evaluate(element => element === document.activeElement), true);
    await page.locator('[name=search]').fill('user\\d'); await page.locator('input[name=replace]').fill('account');
    await page.locator('[name=re]').check(); await page.locator('[name=replaceAll]').click();
    assert.equal(await readDoc(page), 'account\naccount');
    await page.locator('[name=close]').click();
    page.once('dialog', dialog => dialog.dismiss());
    await page.getByRole('button', { name: 'Close script.ps1', exact: true }).click();
    assert.equal(await page.getByRole('tab', { name: /script.ps1/ }).count(), 1, 'Canceled discard must keep tab');
    // Open UTF-16 content with CRLF and download exactly those bytes after an edit.
    await page.locator('#file-input').setInputFiles({ name: 'unicode.ps1', mimeType: 'text/plain', buffer: Buffer.from(encodeFile('España 😀\nnext\n', 'utf-16be', 'CRLF')) });
    await page.waitForFunction(() => document.getElementById('filename').value === 'unicode.ps1');
    assert.equal(await page.locator('#encoding').inputValue(), 'utf-16be');
    assert.equal(await page.locator('#eol').inputValue(), 'CRLF');
    await content.fill('Edited 😀\nnext\n');
    const [download] = await Promise.all([page.waitForEvent('download'), page.locator('#save').click()]);
    assert.deepEqual(await fs.readFile(await download.path()), Buffer.from(encodeFile('Edited 😀\nnext\n', 'utf-16be', 'CRLF')));
    assert.match(await page.locator('#save-state').innerText(), /Unsaved/);
    // Recovery is explicitly enabled, persisted, offered after reload, and deletable.
    await page.locator('#recovery').check();
    await page.waitForFunction(() => Boolean(localStorage.getItem('d0xd-editor-drafts-v1')));
    page.once('dialog', dialog => dialog.accept()); await page.reload();
    await page.locator('#recovery-banner').waitFor({ state: 'visible' });
    await page.locator('#restore-drafts').click();
    assert.equal(await page.getByRole('tab').count(), 3);
    assert.equal(await readDoc(page), 'Edited 😀\nnext\n');
    await page.locator('#delete-drafts').click();
    assert.equal(await page.evaluate(() => localStorage.getItem('d0xd-editor-drafts-v1')), null);
    assert.equal(await page.locator('#recovery').isChecked(), false);
    await page.locator('#wrap').uncheck(); await page.locator('#wrap').check();
    await page.locator('#filename').fill('Network-Audit.ps1'); await page.locator('#filename').press('Tab');
    await content.fill('# Local network inventory\nparam([string]$ComputerName = $env:COMPUTERNAME)\n\nGet-NetIPConfiguration | ForEach-Object {\n    [pscustomobject]@{\n        Computer = $ComputerName\n        Adapter  = $_.InterfaceAlias\n        Address  = $_.IPv4Address.IPAddress\n    }\n}\n');
    await page.screenshot({ path: '/tmp/browser-editor-desktop.png', fullPage: true });
    await page.setViewportSize({ width: 390, height: 844 });
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true, 'Mobile overflow');
    await page.screenshot({ path: '/tmp/browser-editor-mobile.png', fullPage: true });
    await page.setViewportSize({ width: 320, height: 700 });
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true, 'Small mobile overflow');
    console.log('PASS: Tabs/history, language detection, regex replace, discard cancel, byte-exact download, recovery, mobile layout.');
    // Exercise file-picker writes through a test handle; no actual files are overwritten.
    const direct = await context.newPage(); direct.on('pageerror', e => errors.push(e.message));
    await direct.addInitScript(() => {
      window.writes = []; window.failWrite = false;
      const handle = {
        name: 'original.ps1',
        getFile: async () => new File(['# original\r\n'], 'original.ps1'),
        createWritable: async () => {
          if (window.failWrite) throw new DOMException('Denied', 'NotAllowedError');
          return { write: async bytes => { window.writes.push(Array.from(bytes)); }, close: async () => { if (window.holdClose) await new Promise(resolve => { window.finishSave = resolve; }); }, abort: async () => {} };
        }
      };
      window.showOpenFilePicker = async () => [handle];
      window.showSaveFilePicker = async () => {
        if (window.cancelSave) throw new DOMException('Canceled', 'AbortError');
        return { ...handle, name: 'saved.ps1' };
      };
    });
    await direct.goto(base + '/editor/'); await direct.locator('.cm-content').waitFor();
    await direct.locator('#open').click();
    await direct.waitForFunction(() => document.getElementById('filename').value === 'original.ps1');
    await direct.locator('.cm-content').fill('# changed\n'); await direct.locator('.cm-content').focus(); await direct.keyboard.press('Control+s');
    await direct.waitForFunction(() => document.getElementById('message').textContent === 'Saved original.ps1.');
    assert.equal(await direct.locator('#save-state').innerText(), 'No unsaved changes');
    assert.equal(Buffer.from(await direct.evaluate(() => writes[0])).toString(), '# changed\r\n');
    await direct.locator('#save-as').click();
    await direct.waitForFunction(() => document.getElementById('filename').value === 'saved.ps1');
    await direct.evaluate(() => { holdClose = true; });
    await direct.locator('.cm-content').fill('snapshot'); await direct.locator('#save').click();
    await direct.waitForFunction(() => typeof finishSave === 'function');
    await direct.locator('.cm-content').fill('newer changes'); await direct.evaluate(() => finishSave());
    await direct.waitForFunction(() => document.getElementById('message').textContent === 'Saved saved.ps1.');
    assert.match(await direct.locator('#save-state').innerText(), /Unsaved/, 'Edits during save must stay dirty');
    assert.equal(Buffer.from(await direct.evaluate(() => writes.at(-1))).toString(), 'snapshot');
    await direct.evaluate(() => { cancelSave = true; }); await direct.locator('#save-as').click();
    await direct.waitForFunction(() => document.getElementById('message').textContent.startsWith('Save canceled.'));
    assert.equal(await readDoc(direct), 'newer changes');
    await direct.locator('.cm-content').fill('unsaved'); await direct.evaluate(() => { failWrite = true; });
    await direct.locator('#save').click(); await direct.waitForFunction(() => document.getElementById('message').textContent.startsWith('Save failed:'));
    assert.match(await direct.locator('#save-state').innerText(), /Unsaved/);
    assert.deepEqual(errors, []); assert.deepEqual(external, []);
    console.log('PASS: File-picker Save/Save As preserve line endings; permission failure keeps unsaved changes. No page errors or external requests.');
  } finally { await browser.close(); }
})().catch(error => { console.error(error); process.exitCode = 1; });
