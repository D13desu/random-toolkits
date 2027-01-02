const { chromium, firefox } = require('playwright');
const assert = require('node:assert/strict');
const { createServer } = require('node:http');
const fs = require('node:fs/promises');
const { createReadStream } = require('node:fs');
const { createHash } = require('node:crypto');
const path = require('node:path');
const os = require('node:os');

async function hashFile(file) {
  const hash = createHash('sha256');
  for await (const part of createReadStream(file, { highWaterMark: 1024 * 1024 })) hash.update(part);
  return hash.digest('hex');
}
(async () => {
  const root = path.resolve(__dirname, '..'), errors = [], external = [];
  const directory = await fs.mkdtemp(path.join(os.tmpdir(), 'transfer-firefox-'));
  const server = createServer(async (req, res) => {
    try {
      let pathname = decodeURIComponent(new URL(req.url, 'http://localhost').pathname);
      if (pathname.endsWith('/')) pathname += 'index.html';
      const file = path.resolve(root, '.' + pathname);
      if (!file.startsWith(root + path.sep)) throw Error('Bad path');
      const body = await fs.readFile(file);
      res.writeHead(200, { 'Content-Type': { '.html': 'text/html', '.mjs': 'text/javascript', '.css': 'text/css' }[path.extname(file)] || 'application/octet-stream' });
      res.end(body);
    } catch { res.writeHead(404); res.end(); }
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  let chrome, ff;
  try {
    chrome = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH || '/usr/bin/chromium', args: ['--no-sandbox'] });
    const chromiumContext = await chrome.newContext();
    ff = await firefox.launchPersistentContext(path.join(directory, 'firefox-profile'), {
      executablePath: process.env.FIREFOX_PATH || undefined,
      acceptDownloads: true,
      // Model the user's acceptance of the native persistent-storage prompt;
      // quota, filesystem writes, Web Locks, WebRTC and downloads remain native.
      firefoxUserPrefs: { 'dom.storageManager.prompt.testing': true, 'dom.storageManager.prompt.testing.allow': true },
      viewport: { width: 1440, height: 1100 }
    });
    for (const context of [chromiumContext, ff]) {
      context.on('request', request => { if (new URL(request.url()).origin !== base) external.push(request.url()); });
      context.on('page', page => page.on('pageerror', error => errors.push(error.message)));
    }
    const sender = await chromiumContext.newPage(), receiver = await ff.newPage();
    async function files(page) {
      return page.evaluate(async () => {
        const { TEMP_DIRECTORY } = await import('/transfer/temporary-storage.mjs?v=3');
        try { const folder = await (await navigator.storage.getDirectory()).getDirectoryHandle(TEMP_DIRECTORY); return Array.fromAsync(folder.keys()); }
        catch (error) { if (error.name === 'NotFoundError') return []; throw error; }
      });
    }
    async function waitFiles(page, count) {
      await page.waitForFunction(async count => {
        const { TEMP_DIRECTORY } = await import('/transfer/temporary-storage.mjs?v=3');
        try { const folder = await (await navigator.storage.getDirectory()).getDirectoryHandle(TEMP_DIRECTORY); return (await Array.fromAsync(folder.keys())).length === count; }
        catch (error) { if (error.name === 'NotFoundError') return count === 0; throw error; }
      }, count);
    }
    async function pair(source = sender) {
      await source.goto(base + '/transfer/');
      await source.locator('#advanced').evaluate(el => { el.open = true; });
      await source.locator('#pair-mode').selectOption('manual');
      await source.locator('#require-verification').check();
      await source.locator('#stun').uncheck();
      await source.locator('#create').click();
      await source.waitForFunction(() => document.getElementById('invite').value.includes('#invite='));
      await receiver.goto(await source.locator('#invite').inputValue());
      try { await receiver.waitForFunction(() => location.hash === ''); }
      catch (error) {
        console.error('Invite transition failed', { pageErrors: errors, receiverStatus: await receiver.locator('#status').textContent() });
        throw error;
      }
      await receiver.locator('#advanced').evaluate(el => { el.open = true; });
      await receiver.locator('#require-verification').check();
      assert.equal(await receiver.locator('#disk').isChecked(), true);
      assert.match(await receiver.locator('#disk-help').innerText(), /temporary files/);
      await receiver.locator('#stun').uncheck();
      await receiver.locator('#join').click();
      await receiver.waitForFunction(() => document.getElementById('answer').value.length > 10);
      await source.locator('#reply').fill(await receiver.locator('#answer').inputValue());
      await source.locator('#connect').click();
      try {
        await source.waitForFunction(() => !document.getElementById('verified').disabled, null, { timeout: 30000 });
        await receiver.waitForFunction(() => !document.getElementById('verified').disabled);
      } catch (error) {
        for (const [role, page] of [['sender', source], ['receiver', receiver]]) console.error(role, await page.evaluate(() => ({
          status: document.getElementById('status').textContent,
          diagnostics: document.getElementById('connection-info')?.textContent
        })));
        throw error;
      }
      assert.equal(await source.locator('#check').innerText(), await receiver.locator('#check').innerText());
      await source.locator('#verified').check();
      await receiver.locator('#verified').check();
    }
    async function offer(source, file) {
      await source.locator('#file').setInputFiles(file);
      await source.locator('#send').click();
      await receiver.waitForFunction(() => !document.getElementById('accept').disabled);
    }
    async function complete(source, timeout = 30000) {
      await receiver.waitForFunction(() => !document.getElementById('save').disabled || document.getElementById('status').dataset.error === 'true', null, { timeout });
      assert.equal(await receiver.locator('#status').getAttribute('data-error'), 'false', await receiver.locator('#status').innerText());
      await source.waitForFunction(() => document.getElementById('status').textContent.includes('acknowledged'));
      assert.match(await receiver.locator('#status').innerText(), /browser temporary storage/);
    }
    await sender.goto(base + '/');
    assert.equal(await sender.locator('.tool-nav a').first().getAttribute('href'), '/transfer/');
    assert.equal(await sender.locator('.tool-nav a b').first().innerText(), '01');
    await pair();
    const small = Buffer.alloc(3 * 1024 * 1024 + 19, 53);
    await offer(sender, { name: 'firefox-small.bin', mimeType: 'application/octet-stream', buffer: small });
    await receiver.locator('#accept').click();
    await complete(sender);
    await waitFiles(receiver, 1);
    const other = await ff.newPage();
    await other.goto(base + '/transfer/');
    await other.locator('#advanced').evaluate(el => { el.open = true; });
    await other.locator('#cleanup-temp').click();
    assert.equal((await files(receiver)).length, 1, 'another tab must not delete an active completed copy');
    let downloadPromise = receiver.waitForEvent('download');
    await receiver.locator('#save').click();
    let download = await downloadPromise;
    assert.equal(download.suggestedFilename(), 'firefox-small.bin');
    assert.deepEqual(await fs.readFile(await download.path()), small);
    await receiver.locator('#discard').click();
    await waitFiles(receiver, 0);
    console.log('PASS: Chrome to Firefox native temporary-file transfer, download, discard and active-tab protection');
    const batchInputs = [
      { name: 'batch.txt', mimeType: 'text/plain', buffer: Buffer.from('Firefox batch one') },
      { name: 'batch.txt', mimeType: 'text/plain', buffer: Buffer.from('Firefox batch two') },
      { name: 'batch-empty', mimeType: 'text/plain', buffer: Buffer.alloc(0) }
    ];
    await offer(sender, batchInputs);
    assert.equal(await receiver.locator('#batch-manifest li').count(), 3);
    await receiver.locator('#accept').click();
    await sender.waitForFunction(() => document.getElementById('status').textContent.includes('Batch complete'));
    await waitFiles(receiver, 3);
    await other.locator('#cleanup-temp').click();
    await waitFiles(receiver, 3);
    for (let index = 0; index < batchInputs.length; index++) {
      const result = receiver.waitForEvent('download');
      await receiver.locator('#received-files li').nth(index).getByRole('button', { name: 'Save file', exact: true }).click();
      const download = await result;
      assert.equal(download.suggestedFilename(), ['batch.txt', 'batch (2).txt', 'batch-empty'][index]);
      assert.deepEqual(await fs.readFile(await download.path()), batchInputs[index].buffer);
    }
    await receiver.locator('#discard-batch').click();
    await waitFiles(receiver, 0);
    console.log('PASS: one-approval native Firefox batch, protected temporary copies, duplicate/empty names and byte-verified downloads');

    const firefoxSender = await ff.newPage();
    await pair(firefoxSender);
    await offer(firefoxSender, { name: 'firefox-to-firefox.txt', mimeType: 'text/plain', buffer: Buffer.from('Firefox native WebRTC') });
    await receiver.locator('#accept').click();
    await complete(firefoxSender);
    downloadPromise = receiver.waitForEvent('download');
    await receiver.locator('#save').click();
    download = await downloadPromise;
    assert.equal(await fs.readFile(await download.path(), 'utf8'), 'Firefox native WebRTC');
    await receiver.locator('#discard').click();
    await waitFiles(receiver, 0);
    await receiver.locator('#cancel').click();
    console.log('PASS: Firefox to Firefox native WebRTC and temporary-file download');

    const size = Number(process.env.TRANSFER_FIREFOX_TEST_BYTES || 1024 ** 3 + 17);
    const large = path.join(directory, 'firefox-large.bin');
    const input = await fs.open(large, 'w');
    await input.truncate(size);
    await input.write(Buffer.from('firefox-start'), 0, 13, 0);
    await input.write(Buffer.from('firefox-end'), 0, 11, size - 11);
    await input.close();
    await pair();
    await offer(sender, large);
    // Exercise denial with a synthetic low estimate; native storage is untouched.
    await receiver.evaluate(() => { navigator.storage.estimate = async () => ({ quota: 1024, usage: 0 }); });
    await receiver.locator('#accept').click();
    await receiver.waitForFunction(() => document.getElementById('status').textContent.includes('quota'));
    assert.equal((await files(receiver)).length, 0);
    assert.equal(await receiver.locator('#save').isDisabled(), true);
    await receiver.evaluate(() => { delete navigator.storage.estimate; });
    await receiver.locator('#persist').click();
    await receiver.waitForFunction(() => document.getElementById('storage-status').textContent.includes('allowed'));
    assert.equal(await receiver.evaluate(() => navigator.storage.persisted()), true);
    await receiver.locator('#accept').click();
    const progress = setInterval(() => receiver.locator('#status').innerText().then(s => console.log('Firefox large fixture:', s)).catch(() => {}), 15000);
    try { await complete(sender, 600000); } finally { clearInterval(progress); }
    await waitFiles(receiver, 1);
    downloadPromise = receiver.waitForEvent('download', { timeout: 120000 });
    await receiver.locator('#save').click();
    download = await downloadPromise;
    const saved = await download.path();
    assert.equal((await fs.stat(saved)).size, size);
    assert.equal(await hashFile(saved), await hashFile(large));
    await receiver.locator('#discard').click();
    await waitFiles(receiver, 0);
    console.log(`PASS: ${size} byte Chrome to Firefox native transfer and full downloaded-file SHA-256 verification; explicit persistence and quota denial`);

    await offer(sender, large);
    await receiver.locator('#accept').click();
    await receiver.waitForFunction(() => document.getElementById('progress').value > 0);
    await receiver.locator('#cancel').click();
    await waitFiles(receiver, 0);
    assert.equal(await receiver.locator('#save').isDisabled(), true);
    await sender.waitForFunction(() => document.getElementById('cancel').disabled);
    console.log('PASS: native Firefox cancellation deletes the incomplete temporary file');

    const orphan = await ff.newPage();
    await orphan.goto(base + '/transfer/');
    await orphan.evaluate(async () => {
      const { createTemporarySink } = await import('/transfer/temporary-storage.mjs?v=3');
      const sink = await createTemporarySink(3);
      await sink.write(new Uint8Array([1, 2, 3]).buffer);
      window.__orphanResult = await sink.finish();
      const handle = await (await navigator.storage.getDirectory()).getFileHandle('unrelated-fixture', { create: true });
      const stream = await handle.createWritable(); await stream.write('unrelated'); await stream.close();
    });
    assert.equal((await files(orphan)).length, 1);
    await orphan.close(); // Deliberately leave the test result undisposed, like a crashed owner.
    const clean = await ff.newPage();
    await clean.goto(base + '/transfer/');
    await clean.locator('#advanced').evaluate(el => { el.open = true; });
    await waitFiles(clean, 0);
    assert.equal(await clean.evaluate(async () => (await (await navigator.storage.getDirectory()).getFileHandle('unrelated-fixture')).kind), 'file');
    console.log('PASS: later-visit cleanup removes an abandoned file and preserves unrelated site storage');
    await receiver.setViewportSize({ width: 390, height: 844 });
    assert.equal(await receiver.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);
    await receiver.screenshot({ path: '/tmp/browser-transfer-firefox-mobile.png', fullPage: true });
    assert.deepEqual(errors, []);
    assert.deepEqual(external, []);
    console.log('PASS: Firefox mobile layout, no page errors, no external HTTP requests; File transfer is homepage slot 1');
  } finally { await ff?.close(); await chrome?.close(); await fs.rm(directory, { recursive: true, force: true }); await new Promise(resolve => server.close(resolve)); }
})().catch(error => { console.error(error); process.exitCode = 1; });
