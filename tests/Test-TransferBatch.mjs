import { test } from 'node:test';
import assert from 'node:assert/strict';
import { setImmediate } from 'node:timers/promises';
import { File } from 'node:buffer';
import { TransferPeer } from '../transfer/peer.mjs';
import { batchOffer, directoryBatch } from '../transfer/batch.mjs';
import { MemorySink } from '../transfer/receive-sink.mjs';
import { VERSION, MAX_BATCH_FILES, MAX_FILE, randomId, parseControl } from '../transfer/protocol.mjs';
import { iceConfiguration, DEFAULT_TURN_URLS } from '../transfer/ice-config.mjs';
import { networkFailure } from '../transfer/connection-status.mjs';

const control = value => JSON.stringify(value);
function endpoint(role) {
  const peer = Object.create(TransferPeer.prototype), events = [], sent = [];
  Object.assign(peer, { role, verified: true, closed: false, pending: null, batch: null, abort: new AbortController(),
    pc: { connectionState: 'connected', iceConnectionState: 'connected', close() {} }, messages: Promise.resolve(),
    update: event => events.push(event), touch() {}, reportDiagnostics() {}, resumptionWaiters: new Set() });
  const channel = { label: `d0xd-file-v${VERSION}`, ordered: true, maxRetransmits: null, maxPacketLifeTime: null,
    readyState: 'open', bufferedAmount: 0, close() { this.readyState = 'closed'; },
    send(value) { sent.push(value); this.deliver?.(typeof value === 'string' ? value : value.slice().buffer); } };
  peer.watchChannel(channel);
  return { peer, channel, sent, events };
}
async function until(predicate, details = () => '') {
  for (let n = 0; n < 1000; n++) { if (predicate()) return; await setImmediate(); }
  assert.fail('Timed out waiting for fixture: ' + details());
}
test('batch metadata sanitizes and uniquely names collisions, bounds totals and count', () => {
  const offer = batchOffer([new File(['a'], '../same.txt'), new File(['b'], 'same.txt'), new File([], 'SAME.TXT')]);
  assert.deepEqual(offer.items.map(i => i.name), ['same.txt', 'same (2).txt', 'SAME (3).TXT']);
  assert.equal(offer.size, 2);
  assert.throws(() => batchOffer([]), /between/);
  assert.throws(() => batchOffer(Array(MAX_BATCH_FILES + 1).fill({ name: 'a', size: 0 })), /between/);
  assert.throws(() => batchOffer([{ name: 'a', size: MAX_FILE }, { name: 'b', size: 1 }]), /safe counter/);
  assert.throws(() => parseControl(control({ ...offer, items: [offer.items[0], offer.items[0]] })), /Duplicate/);
  assert.throws(() => parseControl(control({ ...offer, items: [offer.items[0], { ...offer.items[1], name: 'SAME.TXT' }] })), /Duplicate/);
});
test('a 1000-file offer uses small bounded messages and is not exposed until the manifest ends', async () => {
  const s = endpoint('sender'), r = endpoint('receiver');
  const files = Array.from({ length: MAX_BATCH_FILES }, (_, i) => new File([], `${i}-${'é'.repeat(100)}.txt`));
  await s.peer.offerFiles(files);
  assert.equal(s.sent.length, MAX_BATCH_FILES + 2);
  for (const text of s.sent) assert.ok(Buffer.byteLength(text) < 2048);
  for (const text of s.sent.slice(0, -1)) await r.peer.receive(text);
  assert.equal(r.peer.batch, null);
  assert.equal(r.events.length, 0);
  await r.peer.receive(s.sent.at(-1));
  assert.equal(r.peer.batch.items.length, MAX_BATCH_FILES);
  assert.equal(r.events.at(-1).kind, 'batch-incoming');
  s.peer.close(); r.peer.close();
});
test('approval gates all writes and every later file must match the approved manifest', async () => {
  const r = endpoint('receiver'), offer = batchOffer([new File(['a'], 'a'), new File(['b'], 'b')]);
  await r.peer.receive(control(offer));
  await assert.rejects(() => r.peer.receive(control({ kind: 'file', ...offer.items[0] })), /approved batch/);
  let opened = 0;
  r.peer.acceptBatch(item => { opened++; return new MemorySink(item.size); });
  await assert.rejects(() => r.peer.receive(control({ kind: 'file', ...offer.items[0], name: 'other' })), /approved batch/);
  await assert.rejects(() => r.peer.receive(control({ kind: 'file', ...offer.items[0], size: 2 })), /approved batch/);
  assert.equal(opened, 0);
  r.peer.close();
});
test('one approval sends sequential empty/nonempty files and waits for each native receipt', async () => {
  const s = endpoint('sender'), r = endpoint('receiver');
  s.channel.deliver = data => queueMicrotask(() => r.channel.onmessage({ data }));
  r.channel.deliver = data => queueMicrotask(() => s.channel.onmessage({ data }));
  const files = [new File(['first'], 'first.txt'), new File([], 'empty'), new File(['last'], 'last.txt')];
  let release, opened = 0;
  const gate = new Promise(resolve => { release = resolve; });
  await s.peer.offerFiles(files);
  await until(() => r.peer.batch);
  assert.equal(opened, 0);
  r.peer.acceptBatch(item => {
    const sink = new MemorySink(item.size), finish = sink.finish.bind(sink);
    if (++opened === 1) sink.finish = async () => { await gate; return finish(); };
    return sink;
  });
  await until(() => r.peer.pending?.phase === 'saving');
  assert.equal(opened, 1);
  assert.equal(s.peer.pending.phase, 'awaiting-receipt');
  assert.equal(r.events.filter(e => e.kind === 'received').length, 0);
  release();
  await until(() => s.events.some(e => e.kind === 'sent' && e.batch.complete), () => JSON.stringify([s.events, r.events]));
  const results = r.events.filter(e => e.kind === 'received');
  assert.deepEqual(await Promise.all(results.map(e => e.blob.text())), ['first', '', 'last']);
  assert.equal(opened, 3);
  assert.equal(r.peer.batch, null); assert.equal(s.peer.batch, null);
  assert.deepEqual(results.map(e => e.batch.index), [0, 1, 2]);
  s.peer.close(); r.peer.close();
});
test('incomplete/foreign/overfull manifest fragments fail without accepting files', async () => {
  for (const bad of [
    { kind: 'batch-end' }, { kind: 'batch-item', item: { id: randomId(), name: 'a', size: 0 }, foreign: true }
  ]) {
    const r = endpoint('receiver'), id = randomId();
    await r.peer.receive(control({ kind: 'batch-start', id, count: 2 }));
    const { foreign, ...message } = bad;
    await assert.rejects(() => r.peer.receive(control({ ...message, id: foreign ? randomId() : id })), /manifest|identity/);
    assert.equal(r.peer.batch, null); r.peer.close();
  }
});
test('cancel during sink preparation aborts the late sink without accepting or writing', async () => {
  const r = endpoint('receiver'), offer = batchOffer([new File([], 'a'), new File([], 'b')]);
  await r.peer.receive(control(offer));
  let release, aborted = 0;
  r.peer.acceptBatch(() => new Promise(resolve => { release = resolve; }));
  const preparing = assert.rejects(() => r.peer.receive(control({ kind: 'file', ...offer.items[0] })), /cancelled/);
  await until(() => release);
  r.peer.close('Cancelled');
  release({ abort: async () => { aborted++; } }); await preparing;
  assert.equal(aborted, 1);
  assert.ok(!r.sent.some(s => JSON.parse(s).kind === 'accept'));
});
test('batch cancellation preserves completed copies and discards the active incomplete file', async () => {
  const s = endpoint('sender'), r = endpoint('receiver');
  s.channel.deliver = data => queueMicrotask(() => r.channel.onmessage({ data }));
  r.channel.deliver = data => queueMicrotask(() => s.channel.onmessage({ data }));
  let release, aborted = 0, opened = 0;
  const blocked = new Promise(resolve => { release = resolve; });
  await s.peer.offerFiles([new File(['complete'], 'first'), new File(['incomplete'], 'second')]);
  await until(() => r.peer.batch);
  r.peer.acceptBatch(item => {
    if (++opened === 1) return new MemorySink(item.size);
    return { write: () => blocked, abort: async () => { aborted++; }, finish: async () => assert.fail('Incomplete file must not commit') };
  });
  await until(() => opened === 2);
  r.peer.close('Cancelled'); s.peer.close('Cancelled'); release();
  await r.peer.messages; await s.peer.messages;
  const results = r.events.filter(e => e.kind === 'received');
  assert.equal(results.length, 1); assert.equal(await results[0].blob.text(), 'complete');
  assert.equal(aborted, 1); assert.ok(!s.events.some(e => e.kind === 'sent' && e.batch.complete));
});
test('directory batches create a new subfolder and refuse existing destination files', async () => {
  const notFound = () => Object.assign(Error('Missing'), { name: 'NotFoundError' });
  const files = new Map(), writes = [], existing = { marker: true };
  const directory = { getFileHandle: async (name, options) => {
    if (files.has(name)) return files.get(name);
    if (!options?.create) throw notFound();
    const handle = { createWritable: async () => ({ write: async blob => writes.push(await blob.text()), close: async () => {}, abort: async () => {} }) };
    files.set(name, handle); return handle;
  } };
  let folder;
  const parent = { getDirectoryHandle: async (name, options) => { if (!options?.create) throw notFound(); folder = name; return directory; } };
  const target = await directoryBatch(parent);
  assert.match(folder, /^d0xd-transfer-/);
  files.set('existing', existing);
  await assert.rejects(() => target.createSink({ name: 'existing' }), /refusing/);
  await assert.rejects(() => target.createSink({ name: '../outside' }), /Unsafe/);
  const sink = await target.createSink({ name: 'new' });
  await sink.write(new TextEncoder().encode('safe').buffer); await sink.finish();
  assert.deepEqual(writes, ['safe']); assert.equal(files.get('existing'), existing);
});
test('TURN builds local ICE configuration, validates inputs and preserves explicit opt-in', () => {
  const turn = { enabled: true, urls: DEFAULT_TURN_URLS, username: 'issued-user', credential: 'issued-session-password', relayOnly: true };
  const config = iceConfiguration(false, turn);
  assert.equal(config.iceTransportPolicy, 'relay');
  assert.equal(config.iceServers.length, 1);
  assert.equal(config.iceServers[0].username, turn.username);
  assert.deepEqual(iceConfiguration(false).iceServers, []);
  assert.throws(() => iceConfiguration(false, { relayOnly: true }), /Enable TURN/);
  for (const urls of ['https://turn.d0xd.com', 'turn:user:password@turn.d0xd.com', 'turn:host:0', 'turn:host:65536', 'turns:host?transport=udp'])
    assert.throws(() => iceConfiguration(false, { ...turn, urls }), /TURN URLs/);
  assert.throws(() => iceConfiguration(false, { ...turn, credential: '' }), /username and password/);
  assert.match(networkFailure('browser-failed', false, true), /TURN is configured/);
  assert.ok(!networkFailure('browser-failed', false, true).includes('no relay is configured'));
});
test('TURN diagnostics never include the server URL, username or password', t => {
  const previous = globalThis.RTCPeerConnection;
  let config;
  globalThis.RTCPeerConnection = class {
    connectionState = 'new'; iceConnectionState = 'new';
    constructor(value) { config = value; } close() {}
  };
  const peer = new TransferPeer(() => {}, { stun: false, turn: { enabled: true, urls: DEFAULT_TURN_URLS, username: 'synthetic-user', credential: 'synthetic-password', relayOnly: true } });
  t.after(() => { peer.close(); globalThis.RTCPeerConnection = previous; });
  assert.equal(config.iceTransportPolicy, 'relay');
  const details = peer.diagnostics(), text = JSON.stringify(details);
  assert.equal(details.turnConfigured, true); assert.equal(details.relayOnly, true);
  for (const secret of ['synthetic-user', 'synthetic-password', 'turn.d0xd.com']) assert.ok(!text.includes(secret));
});
