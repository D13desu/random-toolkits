import { test } from 'node:test';
import assert from 'node:assert/strict';
import { setImmediate } from 'node:timers/promises';
import { TransferPeer } from '../transfer/peer.mjs';
import { DiskSink } from '../transfer/receive-sink.mjs';
import { VERSION, FINAL_SAVE_TIMEOUT_MS, RECEIPT_WAIT_MS, randomId } from '../transfer/protocol.mjs';

const settle = () => setImmediate();
function fixture(t) {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const previous = globalThis.RTCPeerConnection, events = [], sent = [];
  globalThis.RTCPeerConnection = class {
    connectionState = 'connected'; iceConnectionState = 'connected';
    close() { this.connectionState = this.iceConnectionState = 'closed'; }
  };
  const peer = new TransferPeer(event => events.push(event));
  peer.role = 'receiver'; peer.verified = true;
  const channel = { label: `d0xd-file-v${VERSION}`, ordered: true, maxRetransmits: null, maxPacketLifeTime: null,
    readyState: 'open', send: value => sent.push(JSON.parse(value)), close() { this.readyState = 'closed'; this.onclose(); } };
  peer.watchChannel(channel);
  clearTimeout(peer.deadline); // A paired channel has already cleared this in production.
  let release, reject, aborted = 0;
  const closing = new Promise((resolve, fail) => { release = resolve; reject = fail; });
  const sink = new DiskSink({ write: async () => {}, close: () => closing, abort: async () => { aborted++; } });
  const id = randomId(), done = JSON.stringify({ kind: 'done', id });
  t.after(() => { release(); peer.close(); globalThis.RTCPeerConnection = previous; });
  const prepare = async (size = 3) => {
    await peer.receive(JSON.stringify({ kind: 'file', id, name: 'fixture.bin', size }));
    peer.accept(sink);
  };
  return { peer, channel, events, sent, sink, done, prepare, release, reject, aborted: () => aborted };
}
test('100% bytes, EOF and confirmed native save are separate stages; close can exceed 30 seconds', async t => {
  const f = fixture(t);
  await f.prepare();
  await f.peer.receive(new Uint8Array([1, 2, 3]).buffer);
  assert.equal(f.events.at(-1).kind, 'awaiting-end');
  assert.equal(f.peer.pending.phase, 'receiving');
  const saving = f.peer.receive(f.done);
  await settle();
  assert.equal(f.peer.localSaveStatus, 'finalizing');
  assert.ok(f.events.some(e => e.kind === 'finalizing' && e.target === 'disk'));
  t.mock.timers.tick(31000);
  await settle();
  assert.equal(f.peer.closed, false);
  assert.ok(!f.sent.some(e => e.kind === 'received'));
  f.release(); await saving;
  assert.equal(f.peer.localSaveStatus, 'completed');
  assert.equal(f.events.filter(e => e.kind === 'received').length, 1);
  assert.ok(f.sent.some(e => e.kind === 'received'));
});
test('connection loss during final save preserves local commit and reports lost acknowledgement', async t => {
  const f = fixture(t);
  await f.prepare(0);
  const saving = f.peer.receive(f.done);
  await settle();
  f.channel.close();
  assert.equal(f.peer.closed, false);
  assert.equal(f.aborted(), 0);
  f.release(); await saving; await settle();
  assert.equal(f.peer.closed, true);
  assert.equal(f.peer.localSaveStatus, 'completed');
  const received = f.events.find(e => e.kind === 'received');
  assert.equal(received.saved, true);
  assert.equal(received.acknowledgementSent, false);
  assert.ok(!f.events.some(e => e.kind === 'closed'));
});
test('queued bytes and valid EOF can finish locally after channel close', async t => {
  const f = fixture(t);
  await f.prepare();
  f.channel.onmessage({ data: new Uint8Array([1, 2, 3]).buffer });
  f.channel.onmessage({ data: f.done });
  f.channel.close();
  await settle();
  assert.equal(f.peer.localSaveStatus, 'finalizing');
  f.release(); await f.peer.messages; await settle();
  assert.equal(f.events.find(e => e.kind === 'received').saved, true);
  assert.equal(f.aborted(), 0);
});
test('all bytes without EOF and partial bytes with EOF never commit after disconnect', async t => {
  for (const withEOF of [false, true]) {
    await t.test(String(withEOF), async t => {
      const f = fixture(t);
      await f.prepare();
      f.channel.onmessage({ data: new Uint8Array(withEOF ? [1] : [1, 2, 3]).buffer });
      if (withEOF) f.channel.onmessage({ data: f.done });
      f.channel.close();
      await f.peer.messages; await settle();
      assert.equal(f.peer.closed, true);
      assert.equal(f.aborted(), 1);
      assert.ok(!f.events.some(e => e.kind === 'received'));
      assert.ok(!f.sent.some(e => e.kind === 'received'));
    });
  }
});
test('native security rejection stays a failed save, with no success receipt', async t => {
  const f = fixture(t);
  await f.prepare(0);
  const saving = assert.rejects(() => f.peer.receive(f.done), /SecurityError/);
  await settle();
  f.reject(Object.assign(Error('Browser rejected the save'), { name: 'SecurityError' }));
  await saving;
  assert.equal(f.peer.localSaveStatus, 'failed');
  assert.equal(f.peer.localSaveError, 'SecurityError');
  f.peer.close('Save rejected');
  await settle();
  assert.equal(f.aborted(), 1);
  assert.ok(!f.sent.some(e => e.kind === 'received'));
});
test('final save has a ten-minute bound while ordinary writes retain the 30-second limit', async t => {
  const f = fixture(t);
  await f.prepare(0);
  const saving = assert.rejects(() => f.peer.receive(f.done), /ten minutes/);
  await settle();
  t.mock.timers.tick(FINAL_SAVE_TIMEOUT_MS - 1); await settle();
  assert.equal(f.peer.localSaveStatus, 'finalizing');
  t.mock.timers.tick(1); await saving;
  assert.equal(f.peer.localSaveError, 'FinalSaveTimeoutError');
  const writing = assert.rejects(() => f.peer.io(new Promise(() => {})), /30 seconds/);
  t.mock.timers.tick(30000); await writing;
  assert.equal(RECEIPT_WAIT_MS, FINAL_SAVE_TIMEOUT_MS + 60000);
  assert.ok(!f.sent.some(e => e.kind === 'received'));
});
test('explicit cancellation during finalization never reports success even if native close later resolves', async t => {
  const f = fixture(t);
  await f.prepare(0);
  const saving = assert.rejects(() => f.peer.receive(f.done), /closed/);
  await settle();
  f.peer.close('Cancelled by user');
  f.release(); await saving; await settle();
  assert.equal(f.peer.localSaveStatus, 'cancelled');
  assert.ok(!f.events.some(e => e.kind === 'received'));
  assert.ok(!f.sent.some(e => e.kind === 'received'));
  assert.match(f.events.find(e => e.kind === 'closed').reason, /complete file may remain/);
});
test('sender receipt wait lasts eleven minutes and can accept a delayed save acknowledgement', async t => {
  const f = fixture(t);
  f.peer.role = 'sender';
  f.peer.pending = { id: randomId(), size: 0, bytes: 0, file: {}, phase: 'sending' };
  const id = f.peer.pending.id;
  await f.peer.sendFile(f.peer.pending);
  t.mock.timers.tick(FINAL_SAVE_TIMEOUT_MS); await settle();
  assert.equal(f.peer.closed, false);
  await f.peer.receive(JSON.stringify({ kind: 'received', id }));
  assert.ok(f.events.some(e => e.kind === 'sent'));
  assert.equal(f.peer.pending, null);
});
test('missing final receipt still times out after eleven minutes', async t => {
  const f = fixture(t);
  f.peer.role = 'sender';
  f.peer.pending = { id: randomId(), size: 0, bytes: 0, file: {}, phase: 'sending' };
  await f.peer.sendFile(f.peer.pending);
  t.mock.timers.tick(RECEIPT_WAIT_MS); await settle();
  assert.equal(f.peer.closed, true);
  assert.match(f.events.find(e => e.kind === 'closed').reason, /eleven minutes/);
});
