const { chromium, firefox } = require('playwright');
const assert = require('node:assert/strict');
const { createServer } = require('node:http');
const { once } = require('node:events');
const fs = require('node:fs/promises');
const path = require('node:path');
const os = require('node:os');

(async () => {
  const root = path.resolve(__dirname, '..'), errors = [], requests = [], apiRequests = [];
  const screenshotDir = process.env.TRANSFER_SCREENSHOT_DIR || path.join(os.tmpdir(), 'transfer-previews');
  let service, browser, serviceBase, serviceStopped = false;
  const { createSignallingService } = await import('../transfer/signalling/server.mjs');
  const frontend = createServer(async (req, res) => {
    requests.push(req.url);
    try {
      let pathname = decodeURIComponent(new URL(req.url, 'http://localhost').pathname);
      if (pathname.endsWith('/')) pathname += 'index.html';
      const file = path.resolve(root, '.' + pathname);
      if (!file.startsWith(root + path.sep)) throw Error('Bad path');
      let body = await fs.readFile(file);
      if (pathname === '/transfer/signalling.mjs') body = Buffer.from(body.toString().replace('https://signal.d0xd.com', serviceBase));
      if (pathname === '/transfer/index.html') body = Buffer.from(body.toString().replace("connect-src 'self' https://signal.d0xd.com", `connect-src 'self' ${serviceBase}`));
      res.writeHead(200, { 'Content-Type': { '.html': 'text/html', '.mjs': 'text/javascript', '.css': 'text/css' }[path.extname(file)] || 'application/octet-stream' });
      res.end(body);
    } catch { res.writeHead(404); res.end(); }
  });
  frontend.listen(0, '127.0.0.1'); await once(frontend, 'listening');
  const base = `http://127.0.0.1:${frontend.address().port}`;
  try {
    service = createSignallingService({ origins: [base], waitMs: 100, createLimit: 100,
      createKey: 'synthetic-creation-key', turnSecret: 'synthetic-rest-secret' });
    service.server.on('request', req => apiRequests.push(req.url));
    service.server.listen(0, '127.0.0.1'); await once(service.server, 'listening');
    serviceBase = `http://127.0.0.1:${service.server.address().port}`;
    const useFirefox = process.env.TRANSFER_SIGNAL_BROWSER === 'firefox';
    browser = await (useFirefox ? firefox : chromium).launch(useFirefox
      ? { executablePath: process.env.FIREFOX_PATH || undefined }
      : { executablePath: process.env.CHROMIUM_PATH || '/usr/bin/chromium', args: ['--no-sandbox'] });
    const context = await browser.newContext({ acceptDownloads: true, viewport: { width: 1440, height: 1100 } });
    context.on('page', page => page.on('pageerror', error => errors.push(error.message)));
    // Validate issued TURN configuration without contacting a real relay or STUN
    // with synthetic credentials. Native WebRTC uses only host candidates here.
    await context.addInitScript(() => {
      const Native = window.RTCPeerConnection;
      window.__configs = [];
      window.RTCPeerConnection = class extends Native {
        constructor(config) { window.__configs.push(config); super({ ...config, iceServers: [], iceTransportPolicy: 'all' }); }
      };
    });
    const sender = await context.newPage(), receiver = await context.newPage();
    const inputs = [
      { name: 'automatic.bin', mimeType: 'application/octet-stream', buffer: Buffer.alloc(3 * 1024 * 1024 + 17, 61) },
      { name: 'empty.txt', mimeType: 'text/plain', buffer: Buffer.alloc(0) }
    ];
    await sender.goto(base + '/transfer/');
    assert.equal(await sender.locator('#advanced').getAttribute('open'), null);
    assert.equal(await sender.locator('#pick-files').isEnabled(), true);
    await fs.mkdir(screenshotDir, { recursive: true });
    await sender.screenshot({ path: path.join(screenshotDir, 'transfer-simple-idle.png'), fullPage: true });
    assert.equal(await sender.locator('#pair-mode').inputValue(), 'automatic');
    assert.equal(await sender.locator('#reply').isVisible(), false);
    await sender.locator('#advanced').evaluate(el => { el.open = true; });
    await sender.locator('#stun').uncheck();
    await sender.locator('#advanced').evaluate(el => { el.open = false; });
    await sender.locator('#file').setInputFiles(inputs);
    await sender.waitForFunction(() => document.getElementById('status').dataset.error === 'true');
    assert.match(await sender.locator('#status').innerText(), /creation key/, JSON.stringify({ errors, apiRequests }));
    assert.equal(await sender.evaluate(() => window.__configs.length), 0);
    await sender.locator('#signal-key-section').evaluate(el => { el.open = true; });
    await sender.locator('#signal-key').fill('synthetic-creation-key');
    await sender.locator('#create').click();
    await sender.waitForFunction(() => document.getElementById('invite').value.includes('#room='));
    const cancelledInvite = await sender.locator('#invite').inputValue();
    await sender.locator('#cancel').click();
    await sender.waitForFunction(() => !document.getElementById('create').disabled);
    const cancelled = await context.newPage(); await cancelled.goto(cancelledInvite); await cancelled.locator('#join').click();
    await cancelled.waitForFunction(() => document.getElementById('status').dataset.error === 'true');
    assert.match(await cancelled.locator('#status').innerText(), /fresh invite|unavailable|expired/i);
    await cancelled.close();
    await sender.locator('#signal-key').fill('synthetic-creation-key'); await sender.locator('#create').click();
    await sender.waitForFunction(() => document.getElementById('invite').value.includes('#room='));
    const invite = await sender.locator('#invite').inputValue();
    assert.equal(await sender.locator('#copy-invite').isVisible(), true, 'waiting sender must be able to copy the generated link');
    await sender.locator('#advanced').evaluate(el => { el.open = false; });
    await sender.screenshot({ path: path.join(screenshotDir, 'transfer-simple-link.png'), fullPage: true });
    assert.ok(invite.length < 200);
    assert.equal(await sender.locator('#signal-key').inputValue(), '');
    const claims = () => apiRequests.filter(url => url.endsWith('/join')).length;
    const before = claims();
    await receiver.goto(invite);
    await receiver.waitForFunction(() => location.hash === '');
    assert.equal(claims(), before, 'opening a link must not consume it');
    assert.equal(await receiver.evaluate(() => window.__configs.length), 0);
    await receiver.locator('#join').click();
    await sender.waitForFunction(() => !document.getElementById('verified').disabled);
    await receiver.waitForFunction(() => !document.getElementById('verified').disabled);
    assert.equal(await sender.locator('#check').innerText(), await receiver.locator('#check').innerText());
    assert.equal(await receiver.locator('#answer').isVisible(), false);
    assert.equal(await receiver.locator('#stun').isChecked(), false, 'receiver adopts the validated offer preference');
    for (const page of [sender, receiver]) {
      const data = await page.evaluate(() => ({ config: window.__configs.at(-1), diagnostics: document.getElementById('connection-info').textContent,
        usernameField: document.getElementById('turn-user').value, passwordField: document.getElementById('turn-password').value }));
      const issued = data.config.iceServers.find(server => server.username);
      assert.ok(issued && issued.credential);
      assert.equal(data.usernameField, ''); assert.equal(data.passwordField, '');
      for (const secret of [issued.username, issued.credential, 'synthetic-rest-secret', 'synthetic-creation-key']) assert.ok(!data.diagnostics.includes(secret));
    }
    const intruder = await context.newPage(); await intruder.goto(invite); await intruder.locator('#join').click();
    await intruder.waitForFunction(() => document.getElementById('status').dataset.error === 'true');
    assert.match(await intruder.locator('#status').innerText(), /fresh invite|unavailable|expired/i);
    await intruder.close();
    // Established transfers must no longer depend on the signalling process.
    await service.stop(); serviceStopped = true;
    assert.equal(await sender.locator('#verified').isChecked(), false);
    assert.equal(await receiver.locator('#verified').isChecked(), false);
    await receiver.locator('#advanced').evaluate(el => { el.open = true; });
    await receiver.locator('#disk').uncheck();
    await receiver.waitForFunction(() => !document.getElementById('accept').disabled);
    assert.equal(await receiver.locator('#received-files li').count(), 0);
    await receiver.locator('#accept').click();
    await sender.waitForFunction(() => document.getElementById('status').textContent.includes('Batch complete'));
    for (let index = 0; index < inputs.length; index++) {
      const saving = receiver.waitForEvent('download');
      await receiver.locator('#received-files li').nth(index).getByRole('button', { name: 'Save file', exact: true }).click();
      const download = await saving;
      assert.deepEqual(await fs.readFile(await download.path()), inputs[index].buffer);
    }
    const beforeDrop = apiRequests.length;
    await sender.evaluate(() => {
      const data = new DataTransfer(); data.items.add(new File(['dragged bytes'], 'dropped.txt', { type: 'text/plain' }));
      document.getElementById('drop-zone').dispatchEvent(new DragEvent('drop', { bubbles: true, cancelable: true, dataTransfer: data }));
    });
    await receiver.waitForFunction(() => !document.getElementById('accept').disabled);
    await receiver.locator('#accept').click();
    await receiver.waitForFunction(() => !document.getElementById('save').disabled);
    const dropped = receiver.waitForEvent('download'); await receiver.locator('#save').click();
    assert.equal(await fs.readFile(await (await dropped).path(), 'utf8'), 'dragged bytes');
    assert.equal(apiRequests.length, beforeDrop, 'dropping more files must reuse the live peer without the stopped signalling service');
    console.log('PASS: one-link real browser pairing, explicit claim, single-use link, issued credential privacy and byte-verified batch after signalling stops');
    const fallback = await context.newPage(); await fallback.goto(base + '/transfer/');
    await fallback.locator('#advanced').evaluate(el => { el.open = true; });
    await fallback.locator('#stun').uncheck();
    await fallback.locator('#file').setInputFiles(inputs);
    await fallback.waitForFunction(() => document.getElementById('status').textContent.includes('Cannot reach'));
    await fallback.locator('#pair-mode').selectOption('manual');
    assert.equal(await fallback.locator('#reply').isVisible(), true);
    await fallback.locator('#create').click();
    await fallback.waitForFunction(() => document.getElementById('invite').value.includes('#invite='));
    await fallback.locator('#reset').click();
    await fallback.setViewportSize({ width: 390, height: 844 });
    assert.equal(await fallback.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);
    for (const url of [...requests, ...apiRequests]) {
      assert.ok(!url.includes('#') && !url.includes('synthetic-creation-key') && !url.includes('synthetic-rest-secret'));
    }
    assert.deepEqual(errors, []);
    console.log('PASS: service unavailable error, working manual fallback, mobile layout and no page errors');
  } finally {
    await browser?.close();
    if (service && !serviceStopped) await service.stop();
    await new Promise(resolve => { frontend.close(resolve); frontend.closeAllConnections(); });
  }
})().catch(error => { console.error(error); process.exitCode = 1; });
