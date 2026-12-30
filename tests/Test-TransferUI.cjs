const { chromium } = require('playwright');
const assert = require('node:assert/strict');
const { createServer } = require('node:http');
const fs = require('node:fs/promises');
const path = require('node:path');

(async () => {
  const root = path.resolve(__dirname, '..');
  const requests = [], errors = [], external = [];
  const server = createServer(async (req, res) => {
    requests.push(req.url);
    try {
      let pathname = decodeURIComponent(new URL(req.url, 'http://localhost').pathname);
      if (pathname.endsWith('/')) pathname += 'index.html';
      const file = path.resolve(root, '.' + pathname);
      if (!file.startsWith(root + path.sep)) throw Error('Bad path');
      res.writeHead(200, { 'Content-Type': { '.html': 'text/html', '.mjs': 'text/javascript', '.css': 'text/css' }[path.extname(file)] || 'application/octet-stream' });
      res.end(await fs.readFile(file));
    } catch { res.writeHead(404); res.end(); }
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  let browser;
  try {
    browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH || '/usr/bin/chromium', args: ['--no-sandbox'] });
    const senderContext = await browser.newContext({ acceptDownloads: true, viewport: { width: 1440, height: 1100 } });
    const receiverContext = await browser.newContext({ acceptDownloads: true, viewport: { width: 1440, height: 1100 } });
    for (const context of [senderContext, receiverContext]) {
      context.on('request', request => { if (new URL(request.url()).origin !== base) external.push(request.url()); });
      await context.addInitScript(() => {
        window.__peers = [];
        const Native = window.RTCPeerConnection;
        if (typeof Native !== 'function') return;
        window.RTCPeerConnection = class extends Native { constructor(...args) { super(...args); window.__peers.push(this); } };
      });
      context.on('page', page => {
        page.on('pageerror', error => errors.push(error.message));
        page.on('console', message => { if (message.type() === 'error') console.error('Browser:', message.text()); });
      });
    }
    const sender = await senderContext.newPage(), receiver = await receiverContext.newPage();
    async function pair() {
      await sender.goto(base + '/transfer/');
      await sender.locator('#create').click();
      await sender.waitForFunction(() => document.getElementById('invite').value.includes('#invite='));
      const link = await sender.locator('#invite').inputValue();
      await receiver.goto(link);
      await receiver.waitForFunction(() => location.hash === '');
      assert.equal(await receiver.evaluate(() => window.__peers.every(p => p.connectionState === 'closed')), true, 'opening an invite must not create a peer or contact STUN');
      await receiver.locator('#join').click();
      await receiver.waitForFunction(() => document.getElementById('answer').value.length > 10);
      await sender.locator('#reply').fill(await receiver.locator('#answer').inputValue());
      await sender.locator('#connect').click();
      try { await sender.waitForFunction(() => !document.getElementById('verified').disabled, null, { timeout: 20000 }); }
      catch (error) {
        for (const page of [sender, receiver]) console.error(await page.evaluate(() => ({
          status: document.getElementById('status').textContent,
          peers: window.__peers.map(p => ({ connection: p.connectionState, ice: p.iceConnectionState, gathering: p.iceGatheringState }))
        })));
        throw error;
      }
      await receiver.waitForFunction(() => !document.getElementById('verified').disabled);
      assert.equal(await sender.locator('#check').innerText(), await receiver.locator('#check').innerText());
      assert.equal(await sender.locator('#file').isDisabled(), true);
      await sender.locator('#verified').check();
    }
    await pair();
    const payload = Buffer.alloc(3 * 1024 * 1024 + 19);
    for (let i = 0; i < payload.length; i++) payload[i] = (i * 13 + 19) % 256;
    await sender.locator('#file').setInputFiles({ name: 'sample.bin', mimeType: 'application/octet-stream', buffer: payload });
    await sender.locator('#send').click();
    await receiver.waitForFunction(() => document.getElementById('file-info').textContent.includes('sample.bin'));
    assert.equal(await receiver.locator('#accept').isDisabled(), true, 'receiver must also verify');
    await receiver.locator('#verified').check();
    assert.equal(await receiver.locator('#save').isDisabled(), true, 'no bytes downloadable before acceptance');
    await receiver.locator('#accept').click();
    await receiver.waitForFunction(() => !document.getElementById('save').disabled, null, { timeout: 30000 });
    await sender.waitForFunction(() => document.getElementById('status').textContent.includes('acknowledged'));
    const downloadPromise = receiver.waitForEvent('download');
    await receiver.locator('#save').click();
    const download = await downloadPromise;
    assert.equal(download.suggestedFilename(), 'sample.bin');
    assert.deepEqual(await fs.readFile(await download.path()), payload);
    console.log('PASS: real WebRTC pairing, verification, acceptance, backpressure and byte-for-byte download');
    // Same channel can carry a second file, including an empty one.
    await sender.locator('#file').setInputFiles({ name: 'empty.txt', mimeType: 'text/plain', buffer: Buffer.alloc(0) });
    await sender.locator('#send').click();
    await receiver.waitForFunction(() => !document.getElementById('accept').disabled);
    await receiver.locator('#accept').click();
    await receiver.waitForFunction(() => !document.getElementById('save').disabled);
    const emptyPromise = receiver.waitForEvent('download');
    await receiver.locator('#save').click();
    assert.equal((await fs.readFile(await (await emptyPromise).path())).length, 0);
    // Reject without receiving a third file; cancellation closes both peers.
    await sender.locator('#file').setInputFiles({ name: 'decline.txt', mimeType: 'text/plain', buffer: Buffer.from('not accepted') });
    await sender.locator('#send').click();
    await receiver.waitForFunction(() => !document.getElementById('accept').disabled);
    await receiver.locator('#cancel').click();
    await sender.waitForFunction(() => document.getElementById('cancel').disabled);
    assert.equal(await receiver.evaluate(() => window.__peers.every(p => p.connectionState === 'closed')), true);
    await receiver.locator('#reset').click();
    assert.equal(await receiver.locator('#save').isDisabled(), true);
    console.log('PASS: sequential/empty file, rejection, disconnect and clear');
    // New pairing, cancel an accepted transfer before it completes.
    await pair();
    await receiver.locator('#verified').check();
    await sender.locator('#file').setInputFiles({ name: 'cancel.bin', mimeType: 'application/octet-stream', buffer: Buffer.alloc(40 * 1024 * 1024, 17) });
    await sender.locator('#send').click();
    await receiver.waitForFunction(() => !document.getElementById('accept').disabled);
    await receiver.locator('#accept').click();
    await receiver.locator('#cancel').click();
    assert.equal(await receiver.locator('#save').isDisabled(), true, 'partial data must never be saveable');
    await sender.waitForFunction(() => document.getElementById('cancel').disabled);
    console.log('PASS: mid-transfer cancellation discards partial data');
    // Small mobile viewport and unsupported/invalid signalling errors.
    await sender.locator('#reset').click();
    await sender.setViewportSize({ width: 390, height: 844 });
    await sender.locator('#incoming').fill('<img src=x onerror=alert(1)>');
    await sender.locator('#join').click();
    assert.match(await sender.locator('#status').innerText(), /Invalid connection code/);
    assert.equal(await sender.locator('main img').count(), 0);
    assert.equal(await sender.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);
    await sender.screenshot({ path: '/tmp/browser-transfer-mobile.png', fullPage: true });
    await sender.setViewportSize({ width: 1440, height: 1100 });
    await sender.locator('#reset').click();
    await sender.screenshot({ path: '/tmp/browser-transfer-desktop.png', fullPage: true });
    const unsupported = await senderContext.newPage();
    await unsupported.addInitScript(() => { window.RTCPeerConnection = undefined; });
    await unsupported.goto(base + '/transfer/');
    assert.match(await unsupported.locator('#status').innerText(), /needs HTTPS/);
    assert.equal(await unsupported.locator('#create').isDisabled(), true);
    await unsupported.locator('#reset').click();
    assert.equal(await unsupported.locator('#join').isDisabled(), true);
    await unsupported.close();
    assert.ok(requests.every(url => !url.includes('#') && !url.includes('invite=')), 'signalling never sent to the HTTP server');
    assert.deepEqual(external, [], 'no external HTTP/WebSocket requests in default mode');
    assert.deepEqual(errors, []);
    console.log('PASS: malformed input, mobile layout, fragment privacy and no page errors');
  } finally { await browser?.close(); await new Promise(resolve => server.close(resolve)); }
})().catch(error => { console.error(error); process.exitCode = 1; });
