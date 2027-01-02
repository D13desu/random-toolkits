const { chromium } = require('playwright');
const assert = require('node:assert/strict');
const { createServer } = require('node:http');
const fs = require('node:fs/promises');
const path = require('node:path');
const os = require('node:os');
const { createHash } = require('node:crypto');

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
  const fixtureDirectory = await fs.mkdtemp(path.join(os.tmpdir(), 'transfer-large-'));
  const screenshotDir = process.env.TRANSFER_SCREENSHOT_DIR || fixtureDirectory;
  await fs.mkdir(screenshotDir, { recursive: true });
  let browser, receiverContext;
  try {
    browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH || '/usr/bin/chromium', args: ['--no-sandbox'] });
    const senderContext = await browser.newContext({ acceptDownloads: true, viewport: { width: 1440, height: 1100 } });
    // A disposable persistent profile gives the native test destination a disk
    // backing; incognito OPFS may be RAM-backed and unsuitable for GiB fixtures.
    receiverContext = await chromium.launchPersistentContext(path.join(fixtureDirectory, 'receiver-profile'), {
      executablePath: process.env.CHROMIUM_PATH || '/usr/bin/chromium', args: ['--no-sandbox'],
      acceptDownloads: true, viewport: { width: 1440, height: 1100 }
    });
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
      await sender.locator('#advanced').evaluate(el => { el.open = true; });
      await sender.locator('#pair-mode').selectOption('manual');
      await sender.locator('#require-verification').check();
      assert.equal(await sender.locator('#stun').isChecked(), true, 'public STUN starts enabled');
      await sender.locator('#stun').uncheck(); // Tests use local candidates; do not contact public infrastructure.
      await sender.locator('#create').click();
      await sender.waitForFunction(() => document.getElementById('invite').value.includes('#invite='));
      const link = await sender.locator('#invite').inputValue();
      await receiver.goto(link);
      await receiver.waitForFunction(() => location.hash === '');
      await receiver.locator('#advanced').evaluate(el => { el.open = true; });
      await receiver.locator('#require-verification').check();
      assert.equal(await receiver.evaluate(() => window.__peers.every(p => p.connectionState === 'closed')), true, 'opening an invite must not create a peer or contact STUN');
      await receiver.locator('#stun').uncheck();
      await receiver.locator('#disk').uncheck(); // Exercise the cross-browser memory fallback first.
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
    // Synthetic state transition over a real open WebRTC channel. This tests UI
    // recovery handling, not a physical 5G/Wi-Fi handover or NAT traversal.
    await sender.evaluate(() => {
      const peer = window.__peers.at(-1);
      Object.defineProperty(peer, 'connectionState', { configurable: true, get: () => 'disconnected' });
      Object.defineProperty(peer, 'iceConnectionState', { configurable: true, get: () => 'disconnected' });
      peer.dispatchEvent(new Event('connectionstatechange'));
    });
    await sender.waitForFunction(() => document.getElementById('status').textContent.includes('15 seconds'));
    assert.equal(await sender.locator('#file').isDisabled(), true);
    assert.equal(await sender.locator('#cancel').isDisabled(), false);
    assert.equal(JSON.parse(await sender.locator('#connection-info').textContent()).recovering, true);
    await sender.evaluate(() => {
      const peer = window.__peers.at(-1);
      delete peer.connectionState;
      delete peer.iceConnectionState;
      peer.dispatchEvent(new Event('connectionstatechange'));
    });
    await sender.waitForFunction(() => document.getElementById('status').textContent.includes('Connection restored'));
    assert.equal(await sender.locator('#file').isDisabled(), false);
    assert.equal(await sender.evaluate(() => window.__peers.length), 1);
    console.log('PASS: synthetic transient-disconnect UI preserves the same real WebRTC session');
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
    // A single approval covers the manifest; memory results remain individually
    // downloadable instead of being silently replaced by the next batch file.
    const batchInputs = [
      { name: 'same.txt', mimeType: 'text/plain', buffer: Buffer.from('batch first') },
      { name: 'same.txt', mimeType: 'text/plain', buffer: Buffer.from('batch second') },
      { name: 'empty.txt', mimeType: 'text/plain', buffer: Buffer.alloc(0) }
    ];
    await sender.locator('#file').setInputFiles(batchInputs);
    await sender.locator('#send').click();
    await receiver.waitForFunction(() => !document.getElementById('accept').disabled);
    assert.equal(await receiver.locator('#batch-manifest li').count(), 3);
    assert.equal(await receiver.locator('#received-files li').count(), 0);
    await receiver.locator('#accept').click();
    await sender.waitForFunction(() => document.getElementById('status').textContent.includes('Batch complete'));
    assert.equal(await receiver.locator('#received-files li').count(), 3);
    assert.match(await receiver.locator('#batch-status').innerText(), /3 of 3.*batch complete/);
    for (let index = 0; index < batchInputs.length; index++) {
      const saved = receiver.waitForEvent('download');
      await receiver.locator('#received-files li').nth(index).getByRole('button', { name: 'Save file', exact: true }).click();
      const file = await saved;
      assert.equal(file.suggestedFilename(), ['same.txt', 'same (2).txt', 'empty.txt'][index]);
      assert.deepEqual(await fs.readFile(await file.path()), batchInputs[index].buffer);
    }
    await receiver.locator('#discard-batch').click();
    assert.equal(await receiver.locator('#received-files li').count(), 0);
    console.log('PASS: one-approval memory batch, duplicate names, empty file and individual byte-verified downloads');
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
    // Choose a real native writable handle through a mocked picker. Only the
    // browser's disposable origin-private test area is touched; the OS picker UI
    // itself is not automated. Production does not use origin-private storage.
    await pair();
    await receiver.locator('#verified').check();
    await receiver.evaluate(() => {
      window.__diskWrites = 0;
      window.__diskAborted = false;
      window.showSaveFilePicker = async ({ suggestedName }) => {
        const directory = await navigator.storage.getDirectory();
        const native = await directory.getFileHandle('test-' + suggestedName, { create: true });
        window.__diskHandle = native;
        return { createWritable: async options => {
          const stream = await native.createWritable(options);
          return {
            write: async data => { window.__diskWrites++; await stream.write(data); },
            close: async () => {
              await new Promise(resolve => { window.__releaseClose = resolve; });
              await stream.close();
            },
            abort: async () => { window.__diskAborted = true; await stream.abort(); }
          };
        } };
      };
    });
    await receiver.locator('#disk').check();
    // Sparse disposable input avoids allocating a gigabyte in Node or Chromium.
    const largeSize = Number(process.env.TRANSFER_LARGE_TEST_BYTES || 1024 ** 3 + 17);
    const largePath = path.join(fixtureDirectory, 'large.bin');
    const source = await fs.open(largePath, 'w+');
    await source.truncate(largeSize);
    await source.write(Buffer.from('large-file-start'), 0, 16, 0);
    await source.write(Buffer.from('large-file-end'), 0, 14, largeSize - 14);
    await source.close();
    await sender.locator('#file').setInputFiles(largePath);
    await sender.locator('#send').click();
    await receiver.waitForFunction(() => !document.getElementById('accept').disabled);
    await receiver.locator('#accept').click();
    await receiver.waitForFunction(() => /[\d.] (?:B|KiB|MiB|GiB)\/s$/.test(document.getElementById('speed').textContent), null, { timeout: 600000 });
    await receiver.locator('#advanced').evaluate(el => { el.open = false; });
    await receiver.screenshot({ path: path.join(screenshotDir, 'transfer-simple-speed.png'), fullPage: true });
    await receiver.locator('#advanced').evaluate(el => { el.open = true; });
    await receiver.waitForFunction(() => document.getElementById('status').textContent.includes('Finalizing destination save'), null, { timeout: 600000 });
    assert.equal(await receiver.locator('#progress').getAttribute('value'), '1');
    assert.equal(await receiver.locator('#save').isDisabled(), true);
    await sender.waitForFunction(() => document.getElementById('status').textContent.includes('Waiting for the receiver to finish saving'));
    assert.ok(!(await receiver.locator('#status').innerText()).includes('save completed'));
    await receiver.waitForFunction(() => typeof window.__releaseClose === 'function');
    await receiver.evaluate(() => window.__releaseClose());
    const progressLog = setInterval(() => receiver.locator('#status').innerText().then(text => console.log('Large fixture:', text)).catch(() => {}), 15000);
    try {
      await receiver.waitForFunction(() => {
        const status = document.getElementById('status');
        return status.textContent.includes('destination save completed') || status.dataset.error === 'true';
      }, null, { timeout: 600000 });
    } finally { clearInterval(progressLog); }
    assert.equal(await receiver.locator('#status').getAttribute('data-error'), 'false', await receiver.locator('#status').innerText());
    await sender.waitForFunction(() => document.getElementById('status').textContent.includes('acknowledged'));
    assert.equal(await receiver.locator('#save').isDisabled(), true, 'no full-file Blob download in disk mode');
    const actual = await receiver.evaluate(async () => {
      const file = await window.__diskHandle.getFile(), hashes = [];
      for (let offset = 0; offset < file.size; offset += 1024 * 1024) {
        const part = await file.slice(offset, offset + 1024 * 1024).arrayBuffer();
        hashes.push(Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', part)), x => x.toString(16).padStart(2, '0')).join(''));
      }
      return { size: file.size, hashes, writes: window.__diskWrites };
    });
    assert.equal(actual.size, largeSize);
    assert.ok(actual.writes > 0);
    const input = await fs.open(largePath, 'r'), expected = [], block = Buffer.alloc(1024 * 1024);
    try {
      for (let offset = 0; offset < largeSize; offset += block.length) {
        const { bytesRead } = await input.read(block, 0, Math.min(block.length, largeSize - offset), offset);
        expected.push(createHash('sha256').update(block.subarray(0, bytesRead)).digest('hex'));
      }
    } finally { await input.close(); }
    assert.deepEqual(actual.hashes, expected);
    console.log(`PASS: ${largeSize} byte real WebRTC disk transfer with complete block-by-block SHA-256 verification; no full-file memory buffer`);
    await receiver.evaluate(async () => {
      window.__batchParent = await (await navigator.storage.getDirectory()).getDirectoryHandle('batch-destination', { create: true });
      const existing = await window.__batchParent.getFileHandle('unrelated.txt', { create: true });
      const writer = await existing.createWritable(); await writer.write('preserve me'); await writer.close();
      window.__directoryCancelled = true;
      window.showDirectoryPicker = async () => {
        if (window.__directoryCancelled) throw new DOMException('Dismissed', 'AbortError');
        return window.__batchParent;
      };
    });
    await sender.locator('#file').setInputFiles(batchInputs);
    await sender.locator('#send').click();
    await receiver.waitForFunction(() => !document.getElementById('accept').disabled);
    await receiver.locator('#accept').click();
    await receiver.waitForFunction(() => document.getElementById('status').textContent.includes('selection cancelled'));
    assert.equal(await receiver.evaluate(async () => Array.fromAsync(window.__batchParent.keys()).then(x => x.length)), 1);
    await receiver.evaluate(() => { window.__directoryCancelled = false; });
    await receiver.locator('#accept').click();
    await sender.waitForFunction(() => document.getElementById('status').textContent.includes('Batch complete'));
    assert.equal(await receiver.locator('#received-files li').count(), 3);
    assert.equal(await receiver.locator('#received-files button').count(), 0, 'native folder saves need no second download');
    const nativeBatch = await receiver.evaluate(async () => {
      const parent = window.__batchParent;
      const folders = (await Array.fromAsync(parent.keys())).filter(name => name.startsWith('d0xd-transfer-'));
      const folder = await parent.getDirectoryHandle(folders[0]), result = {};
      for await (const [name, handle] of folder.entries()) result[name] = await (await handle.getFile()).text();
      return { folderCount: folders.length, result, original: await (await (await parent.getFileHandle('unrelated.txt')).getFile()).text() };
    });
    assert.equal(nativeBatch.folderCount, 1);
    assert.deepEqual(nativeBatch.result, { 'same.txt': 'batch first', 'same (2).txt': 'batch second', 'empty.txt': '' });
    assert.equal(nativeBatch.original, 'preserve me');
    console.log('PASS: one-approval native folder batch, dismissed picker retry, duplicate names and existing-file preservation');
    // Failed/dismissed picker must not accept the file or disconnect the pair.
    await receiver.evaluate(() => { window.showSaveFilePicker = async () => { throw new DOMException('Dismissed', 'AbortError'); }; });
    await sender.locator('#file').setInputFiles({ name: 'not-written.bin', mimeType: 'application/octet-stream', buffer: Buffer.from('cancel picker') });
    await sender.locator('#send').click();
    await receiver.waitForFunction(() => !document.getElementById('accept').disabled);
    await receiver.locator('#accept').click();
    await receiver.waitForFunction(() => document.getElementById('status').textContent.includes('selection cancelled'));
    assert.equal(await receiver.locator('#cancel').isDisabled(), false);
    await receiver.locator('#cancel').click();
    console.log('PASS: cancelled destination picker leaves the offer retryable without receiving data');
    await pair();
    await receiver.locator('#verified').check();
    await receiver.locator('#disk').check();
    await receiver.evaluate(() => {
      window.showSaveFilePicker = async () => {
        const directory = await navigator.storage.getDirectory();
        window.__finalizeHandle = await directory.getFileHandle('offline-save.bin', { create: true });
        return { createWritable: async options => {
          const stream = await window.__finalizeHandle.createWritable(options);
          return { write: data => stream.write(data), abort: () => stream.abort(), close: async () => {
            await new Promise(resolve => { window.__finishOffline = resolve; });
            await stream.close();
          } };
        } };
      };
    });
    await sender.locator('#file').setInputFiles({ name: 'offline-save.bin', mimeType: 'application/octet-stream', buffer: Buffer.from('local save after disconnect') });
    await sender.locator('#send').click();
    await receiver.waitForFunction(() => !document.getElementById('accept').disabled);
    await receiver.locator('#accept').click();
    await receiver.waitForFunction(() => typeof window.__finishOffline === 'function');
    await sender.locator('#cancel').click();
    await receiver.waitForFunction(() => document.getElementById('status').textContent.includes('Finalizing the local save'));
    assert.equal(await receiver.locator('#create').isDisabled(), true, 'local save remains active until native close finishes');
    await receiver.evaluate(() => window.__finishOffline());
    await receiver.waitForFunction(() => document.getElementById('status').textContent.includes('destination save completed'));
    assert.match(await receiver.locator('#connection-status').innerText(), /acknowledgement could not be sent/);
    assert.equal(await receiver.locator('#create').isDisabled(), false);
    assert.equal(await receiver.evaluate(async () => (await window.__finalizeHandle.getFile()).text()), 'local save after disconnect');
    console.log('PASS: real channel disconnect during delayed native close still completes and verifies the local file');
    await pair();
    await receiver.locator('#verified').check();
    await receiver.locator('#disk').check();
    await receiver.evaluate(async () => {
      const directory = await navigator.storage.getDirectory();
      const handle = await directory.getFileHandle('existing-cancel-target.bin', { create: true });
      const original = await handle.createWritable();
      await original.write('existing destination');
      await original.close();
      window.__diskHandle = handle;
      window.__diskAborted = false;
      window.__diskCommitted = false;
      window.__diskWriteStarted = false;
      window.showSaveFilePicker = async () => ({ createWritable: async options => {
        const stream = await handle.createWritable(options);
        let first = true;
        return {
          write: async data => {
            if (first) {
              first = false;
              await new Promise(resolve => { window.__diskRelease = resolve; window.__diskWriteStarted = true; });
            }
            await stream.write(data);
          },
          close: async () => { await stream.close(); window.__diskCommitted = true; },
          abort: async () => { await stream.abort(); window.__diskAborted = true; }
        };
      } });
    });
    await sender.locator('#file').setInputFiles(largePath);
    await sender.locator('#send').click();
    await receiver.waitForFunction(() => !document.getElementById('accept').disabled);
    await receiver.locator('#accept').click();
    await receiver.waitForFunction(() => window.__diskWriteStarted);
    await receiver.locator('#cancel').click();
    await receiver.evaluate(() => window.__diskRelease());
    await receiver.waitForFunction(() => window.__diskAborted);
    assert.equal(await receiver.evaluate(() => window.__diskCommitted), false);
    assert.equal(await receiver.evaluate(async () => (await window.__diskHandle.getFile()).text()), 'existing destination');
    await sender.waitForFunction(() => document.getElementById('cancel').disabled);
    console.log('PASS: disk cancellation aborts pending writes and preserves an existing destination');
    await pair();
    await receiver.locator('#verified').check();
    const oversized = [];
    for (let index = 0; index < 2; index++) {
      const file = path.join(fixtureDirectory, `memory-batch-${index}.bin`), handle = await fs.open(file, 'w');
      await handle.truncate(60 * 1024 * 1024); await handle.close(); oversized.push(file);
    }
    await sender.locator('#file').setInputFiles(oversized); await sender.locator('#send').click();
    await receiver.waitForFunction(() => !document.getElementById('accept').disabled);
    await receiver.locator('#accept').click();
    await receiver.waitForFunction(() => document.getElementById('status').textContent.includes('entire batch must fit'));
    assert.equal(await receiver.locator('#received-files li').count(), 0);
    assert.equal(await receiver.locator('#accept').isDisabled(), false, 'storage choice can be corrected before approval');
    await receiver.locator('#cancel').click();
    console.log('PASS: aggregate memory limit rejects a batch before accepting any bytes');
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
    await sender.locator('#create').click();
    await sender.waitForFunction(() => document.getElementById('invite').value.length > 10);
    await sender.evaluate(() => {
      const peer = window.__peers.at(-1);
      Object.defineProperty(peer, 'connectionState', { configurable: true, get: () => 'failed' });
      Object.defineProperty(peer, 'iceConnectionState', { configurable: true, get: () => 'failed' });
      peer.dispatchEvent(new Event('connectionstatechange'));
    });
    await sender.waitForFunction(() => document.getElementById('connection-status').textContent.includes('Pairing failed before'));
    const failure = JSON.parse(await sender.locator('#connection-info').textContent());
    assert.equal(failure.fileChannelEverOpened, false);
    assert.equal(failure.endCause, 'browser-failed');
    assert.equal(failure.turnConfigured, false);
    await sender.locator('#connection-details').evaluate(element => { element.open = true; });
    await sender.screenshot({ path: '/tmp/browser-transfer-connection-details.png', fullPage: true });
    // Test only configuration plumbing and secrecy. Strip TURN from the native
    // test connection so no real relay service or synthetic login is contacted.
    const relaySettings = await senderContext.newPage();
    await relaySettings.addInitScript(() => {
      const Native = window.RTCPeerConnection;
      window.__turnConfigurations = [];
      window.RTCPeerConnection = class extends Native {
        constructor(config) {
          window.__turnConfigurations.push(config);
          super({ ...config, iceServers: [], iceTransportPolicy: 'all' });
        }
      };
    });
    await relaySettings.goto(base + '/transfer/');
    await relaySettings.locator('#advanced').evaluate(el => { el.open = true; });
    await relaySettings.locator('#pair-mode').selectOption('manual');
    await relaySettings.locator('#stun').uncheck();
    await relaySettings.locator('#turn-settings').evaluate(element => { element.open = true; });
    assert.match(await relaySettings.locator('#turn-urls').inputValue(), /turn:turn\.d0xd\.com:3478/);
    await relaySettings.locator('#relay-only').check();
    assert.equal(await relaySettings.locator('#turn').isChecked(), true);
    await relaySettings.locator('#create').click();
    await relaySettings.waitForFunction(() => document.getElementById('status').textContent.includes('TURN username and password'));
    assert.equal(await relaySettings.evaluate(() => window.__turnConfigurations.length), 0);
    await relaySettings.locator('#turn-user').fill('synthetic-turn-user');
    await relaySettings.locator('#turn-password').fill('synthetic-turn-password');
    await relaySettings.locator('#create').click();
    await relaySettings.waitForFunction(() => document.getElementById('invite').value.length > 10);
    assert.equal(await relaySettings.locator('#turn-user').inputValue(), '');
    assert.equal(await relaySettings.locator('#turn-password').inputValue(), '');
    const relay = await relaySettings.evaluate(() => {
      const invite = document.getElementById('invite').value, code = new URL(invite).hash.slice(8);
      const signalText = new TextDecoder().decode(Uint8Array.from(atob(code.replaceAll('-', '+').replaceAll('_', '/')), char => char.charCodeAt(0)));
      return { config: window.__turnConfigurations[0], invite, signalText,
        diagnostics: document.getElementById('connection-info').textContent, storage: [localStorage.length, sessionStorage.length] };
    });
    assert.equal(relay.config.iceTransportPolicy, 'relay');
    assert.equal(relay.config.iceServers[0].username, 'synthetic-turn-user');
    assert.equal(relay.config.iceServers[0].credential, 'synthetic-turn-password');
    assert.equal(JSON.parse(relay.diagnostics).turnConfigured, true);
    for (const secret of ['synthetic-turn-user', 'synthetic-turn-password']) {
      assert.ok(!relay.invite.includes(secret)); assert.ok(!relay.diagnostics.includes(secret));
      assert.ok(!relay.signalText.includes(secret), 'decoded signalling must exclude relay login details');
    }
    assert.deepEqual(relay.storage, [0, 0]);
    await relaySettings.locator('#reset').click(); await relaySettings.close();
    console.log('PASS: TURN UI validation, relay-only config and credential exclusion (no real TURN connection)');
    const unsupported = await senderContext.newPage();
    await unsupported.addInitScript(() => { window.RTCPeerConnection = undefined; });
    await unsupported.goto(base + '/transfer/');
    assert.match(await unsupported.locator('#status').innerText(), /needs HTTPS/);
    assert.equal(await unsupported.locator('#create').isDisabled(), true);
    await unsupported.locator('#reset').click();
    assert.equal(await unsupported.locator('#join').isDisabled(), true);
    await unsupported.close();
    const memoryOnly = await senderContext.newPage();
    await memoryOnly.addInitScript(() => { window.showSaveFilePicker = undefined; navigator.storage.getDirectory = undefined; });
    await memoryOnly.goto(base + '/transfer/');
    await memoryOnly.locator('#advanced').evaluate(el => { el.open = true; });
    assert.equal(await memoryOnly.locator('#disk').isDisabled(), true);
    assert.equal(await memoryOnly.locator('#disk').isChecked(), false);
    assert.match(await memoryOnly.locator('#disk-help').innerText(), /100 MiB/);
    await memoryOnly.close();
    assert.ok(requests.every(url => !url.includes('#') && !url.includes('invite=')), 'signalling never sent to the HTTP server');
    assert.deepEqual(external, [], 'no external HTTP/WebSocket requests with STUN explicitly disabled for tests');
    assert.deepEqual(errors, []);
    console.log('PASS: malformed input, mobile layout, fragment privacy and no page errors');
  } finally { await receiverContext?.close(); await browser?.close(); await fs.rm(fixtureDirectory, { recursive: true, force: true }); await new Promise(resolve => server.close(resolve)); }
})().catch(error => { console.error(error); process.exitCode = 1; });
