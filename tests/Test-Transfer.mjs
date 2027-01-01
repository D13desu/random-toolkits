import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomId, encodeSignal, decodeSignal, validateSignal, pairingCheck, safeName, parseControl, MAX_FILE, MEMORY_LIMIT, WINDOW, CHUNK, ACK_INTERVAL, VERSION, INVITE_MS } from '../transfer/protocol.mjs';
import { TransferPeer } from '../transfer/peer.mjs';
import { MemorySink, DiskSink } from '../transfer/receive-sink.mjs';

const sdp = char => `v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=fingerprint:sha-256 ${Array(32).fill(char).join(':')}\r\na=sctp-port:5000\r\n`;
const invite = () => ({ v: VERSION, id: randomId(), expires: Date.now() + INVITE_MS, type: 'offer', sdp: sdp('AA'), stun: false });
test('invite codes and fragment links round-trip without storage or network', () => {
  const value = invite(), code = encodeSignal(value);
  assert.deepEqual(decodeSignal(code), value);
  assert.deepEqual(decodeSignal(`https://example.test/transfer/#invite=${code}`), value);
  assert.deepEqual(decodeSignal(`#invite=${code}`), value);
  assert.match(value.id, /^[a-f0-9]{32}$/);
});
test('expired, oversized, malformed and media sessions are rejected', () => {
  for (const change of [{ expires: 0 }, { expires: Date.now() + INVITE_MS * 2 }, { id: 'weak' }, { stun: 'false' },
    { type: 'rollback' }, { sdp: sdp('AA') + 'm=audio 9 UDP/TLS/RTP/SAVPF 0\r\n' },
    { sdp: sdp('AA').replace('sha-256', 'sha-1') }, { sdp: sdp('AA') + 'a=fingerprint:sha-256 BB\r\n' }])
    assert.throws(() => validateSignal({ ...invite(), ...change }));
  for (const value of ['a'.repeat(100400), 'abc+def', 'https://example.test/#nope', '____', '']) assert.throws(() => decodeSignal(value));
});
test('pairing check agrees for both peers and binds session and both certificates', async () => {
  const offer = invite(), answer = { ...offer, type: 'answer', sdp: sdp('BB') };
  const check = await pairingCheck(offer, answer);
  assert.match(check, /^[a-f0-9]{8}( [a-f0-9]{8}){7}$/);
  assert.equal(check, await pairingCheck(offer, answer));
  assert.notEqual(check, await pairingCheck(offer, { ...answer, sdp: sdp('CC') }));
  assert.notEqual(check, await pairingCheck({ ...offer, id: randomId() }, answer));
});
test('file controls enforce exact bounds and safe download names', () => {
  const file = { kind: 'file', id: randomId(), name: '../hello.txt', size: MAX_FILE };
  assert.equal(parseControl(JSON.stringify(file)).name, 'hello.txt');
  assert.equal(parseControl(JSON.stringify({ ...file, size: 0 })).size, 0);
  for (const size of [-1, MAX_FILE + 1, 0.1, '12', null]) assert.throws(() => parseControl(JSON.stringify({ ...file, size })));
  assert.throws(() => parseControl(' '.repeat(2049)));
  assert.throws(() => parseControl(JSON.stringify({ ...file, kind: 'execute' })));
  assert.equal(safeName('C:\\path\\evil\u202etxt.exe'), 'eviltxt.exe');
  assert.equal(safeName('CON.txt'), 'received-file');
  assert.equal(safeName('../..'), 'received-file');
});

// Test protocol state with an inert data-channel double; real WebRTC is exercised separately.
function receiver() {
  const events = [], sent = [];
  const peer = Object.create(TransferPeer.prototype);
  Object.assign(peer, { update: event => events.push(event), role: 'receiver', verified: true, closed: false,
    channel: { readyState: 'open', send: value => sent.push(JSON.parse(value)) }, touch() {}, reportDiagnostics() {} });
  return { peer, events, sent };
}
test('receiver requires acceptance, exact byte count and matching transfer identity', async () => {
  const file = { kind: 'file', id: randomId(), name: 'sample.bin', size: 3 };
  const { peer, events, sent } = receiver();
  await peer.receive(JSON.stringify(file));
  await assert.rejects(() => peer.receive(new Uint8Array([1]).buffer));
  peer.accept();
  await peer.receive(new Uint8Array([1, 2, 3]).buffer);
  await peer.receive(JSON.stringify({ kind: 'done', id: file.id }));
  assert.equal(sent.at(-1).kind, 'received');
  assert.deepEqual(new Uint8Array(await events.at(-1).blob.arrayBuffer()), new Uint8Array([1, 2, 3]));
  assert.equal(peer.pending, null);
  await assert.rejects(() => peer.receive(JSON.stringify({ kind: 'done', id: file.id })));
});
test('partial, oversized, repeated offers and out-of-order data never complete', async () => {
  const file = { kind: 'file', id: randomId(), name: 'a', size: 2 };
  for (const failure of ['partial', 'oversized', 'identity', 'offer']) {
    const { peer, events } = receiver();
    await peer.receive(JSON.stringify(file));
    peer.accept();
    if (failure === 'partial') { await peer.receive(new Uint8Array([1]).buffer); await assert.rejects(() => peer.receive(JSON.stringify({ kind: 'done', id: file.id }))); }
    if (failure === 'oversized') await assert.rejects(() => peer.receive(new Uint8Array([1, 2, 3]).buffer));
    if (failure === 'identity') await assert.rejects(() => peer.receive(JSON.stringify({ kind: 'done', id: randomId() })));
    if (failure === 'offer') await assert.rejects(() => peer.receive(JSON.stringify(file)));
    assert.ok(!events.some(x => x.kind === 'received'));
  }
});
test('zero-byte files finish only after verification and explicit acceptance', async () => {
  const { peer, events } = receiver();
  const id = randomId();
  await peer.receive(JSON.stringify({ kind: 'file', id, name: 'empty', size: 0 }));
  peer.verified = false;
  assert.throws(() => peer.accept());
  peer.verified = true;
  peer.accept();
  await peer.receive(JSON.stringify({ kind: 'done', id }));
  assert.equal(events.at(-1).blob.size, 0);
});
test('foreign reply codes cannot be applied to an invitation', async () => {
  const peer = Object.create(TransferPeer.prototype);
  Object.assign(peer, { role: 'sender', offer: invite(), closed: false });
  await assert.rejects(() => peer.connect({ ...peer.offer, type: 'answer', id: randomId() }), /does not match/);
  await assert.rejects(() => peer.connect({ ...peer.offer, type: 'answer', stun: true }), /does not match/);
});
test('public STUN defaults on, can be disabled, and close releases partial data', () => {
  const previous = globalThis.RTCPeerConnection;
  const events = [];
  class InertPeer {
    constructor(config) { this.config = config; }
    close() { this.stopped = true; }
  }
  globalThis.RTCPeerConnection = InertPeer;
  try {
    const peer = new TransferPeer(event => events.push(event));
    assert.equal(peer.pc.config.iceServers.length, 1);
    peer.pending = { parts: [new ArrayBuffer(16)] };
    peer.close('Cancelled');
    peer.close('Again');
    assert.equal(peer.pending, null);
    assert.equal(peer.pc.stopped, true);
    assert.equal(events.filter(event => event.kind === 'closed').length, 1);
    assert.equal(events[0].reason, 'Cancelled');
    const stunPeer = new TransferPeer(() => {}, { stun: false });
    assert.deepEqual(stunPeer.pc.config.iceServers, []);
    stunPeer.close();
  } finally { globalThis.RTCPeerConnection = previous; }
});
test('no ICE candidates produces a clear policy/network error rather than an unusable invite', async () => {
  const peer = Object.create(TransferPeer.prototype), pc = new EventTarget();
  Object.assign(pc, { setLocalDescription: async () => {}, iceGatheringState: 'complete', localDescription: { sdp: sdp('AA') } });
  Object.assign(peer, { pc, closed: false, abort: new AbortController() });
  await assert.rejects(() => peer.gather({}), /No network candidates/);
});
test('cancellation interrupts candidate gathering and releases its listeners', async () => {
  const peer = Object.create(TransferPeer.prototype), pc = new EventTarget();
  Object.assign(pc, { setLocalDescription: async () => {}, iceGatheringState: 'gathering', close() {} });
  Object.assign(peer, { pc, closed: false, abort: new AbortController(), update() {} });
  const gathering = peer.gather({});
  await Promise.resolve();
  peer.close();
  await assert.rejects(() => gathering, /cancelled/);
});
test('disk file metadata accepts sizes beyond 1 GiB and old pairing versions request a refresh', () => {
  for (const size of [1024 ** 3 + 17, 20 * 1024 ** 3, 5 * 1024 ** 4])
    assert.equal(parseControl(JSON.stringify({ kind: 'file', id: randomId(), name: 'large.bin', size })).size, size);
  assert.throws(() => validateSignal({ ...invite(), v: 1 }), /Refresh both/);
});
test('memory fallback refuses large files before accepting or allocating chunks', async () => {
  assert.throws(() => new MemorySink(MEMORY_LIMIT + 1), /direct-to-disk/);
  const { peer, sent } = receiver();
  await peer.receive(JSON.stringify({ kind: 'file', id: randomId(), name: 'large.bin', size: 1024 ** 3 }));
  assert.throws(() => peer.accept(), /direct-to-disk/);
  assert.equal(peer.pending.phase, 'offered');
  assert.equal(sent.length, 0);
});
test('disk receipt waits for destination close and retains no full-file chunk array', async () => {
  const { peer, events, sent } = receiver(), writes = [];
  const id = randomId();
  let finish;
  const closing = new Promise(resolve => { finish = resolve; });
  const sink = new DiskSink({ write: async data => writes.push(new Uint8Array(await data.arrayBuffer())), close: () => closing, abort: async () => {} });
  await peer.receive(JSON.stringify({ kind: 'file', id, name: 'a', size: 3 }));
  peer.accept(sink);
  await peer.receive(new Uint8Array([1, 2, 3]).buffer);
  assert.equal(peer.pending.parts, undefined);
  const done = peer.receive(JSON.stringify({ kind: 'done', id }));
  assert.ok(!sent.some(x => x.kind === 'received'));
  finish();
  await done;
  assert.equal(events.at(-1).saved, true);
  assert.equal(events.at(-1).blob, undefined);
  assert.deepEqual(writes, [new Uint8Array([1, 2, 3])]);
});
test('disk-full failures never acknowledge completion and abort the writer', async () => {
  const { peer, sent } = receiver();
  let aborted = false;
  const id = randomId();
  const sink = new DiskSink({ write: async () => { throw Error('Disk full'); }, abort: async () => { aborted = true; } });
  await peer.receive(JSON.stringify({ kind: 'file', id, name: 'a', size: 1 }));
  peer.accept(sink);
  await assert.rejects(() => peer.receive(new Uint8Array([1]).buffer), /Disk full/);
  await sink.abort();
  assert.equal(aborted, true);
  assert.ok(!sent.some(x => x.kind === 'received'));
});
test('sender credits bound unacknowledged bytes and reject forged or repeated acknowledgements', async () => {
  const peer = Object.create(TransferPeer.prototype), id = randomId();
  Object.assign(peer, { closed: false, role: 'sender', abort: new AbortController(), touch() {},
    pending: { id, phase: 'sending', bytes: WINDOW, acked: 0 } });
  let resumed = false;
  const waiting = peer.credit(peer.pending, CHUNK).then(() => { resumed = true; });
  await Promise.resolve();
  assert.equal(resumed, false);
  await peer.receive(JSON.stringify({ kind: 'ack', id, bytes: CHUNK }));
  await waiting;
  assert.equal(resumed, true);
  await assert.rejects(() => peer.receive(JSON.stringify({ kind: 'ack', id, bytes: CHUNK })), /repeated/);
  await assert.rejects(() => peer.receive(JSON.stringify({ kind: 'ack', id, bytes: WINDOW + 1 })), /Invalid/);
});
test('cancelling a pending native write aborts after it settles and never commits', async () => {
  let release;
  const writing = new Promise(resolve => { release = resolve; }), operations = [];
  const sink = new DiskSink({ write: () => { operations.push('write'); return writing; },
    close: async () => operations.push('close'), abort: async () => operations.push('abort') });
  const write = sink.write(new Uint8Array(ACK_INTERVAL).buffer);
  const aborted = sink.abort();
  assert.deepEqual(operations, ['write']);
  release();
  await Promise.all([write, aborted]);
  assert.deepEqual(operations, ['write', 'abort']);
  await assert.rejects(() => sink.finish(), /cancelled/);
});
test('native close failure never produces a success receipt', async () => {
  const { peer, sent, events } = receiver(), id = randomId();
  const sink = new DiskSink({ close: async () => { throw Error('Cannot commit'); }, abort: async () => {} });
  await peer.receive(JSON.stringify({ kind: 'file', id, name: 'empty', size: 0 }));
  peer.accept(sink);
  await assert.rejects(() => peer.receive(JSON.stringify({ kind: 'done', id })), /Cannot commit/);
  assert.ok(!sent.some(x => x.kind === 'received'));
  assert.ok(!events.some(x => x.kind === 'received'));
  await sink.abort();
});
test('cancelling a receiver-credit wait rejects promptly', async () => {
  const peer = Object.create(TransferPeer.prototype);
  Object.assign(peer, { closed: false, abort: new AbortController(), pc: { close() {} }, update() {},
    pending: { phase: 'sending', bytes: WINDOW, acked: 0 } });
  const credit = peer.credit(peer.pending, CHUNK);
  peer.close();
  await assert.rejects(() => credit, /cancelled/);
});
test('a remote peer cannot queue more than the bounded receive window', async () => {
  const peer = Object.create(TransferPeer.prototype), events = [];
  Object.assign(peer, { closed: false, abort: new AbortController(), pc: { close() {} }, update: event => events.push(event), messages: Promise.resolve() });
  const channel = { label: `d0xd-file-v${VERSION}`, ordered: true, maxRetransmits: null, maxPacketLifeTime: null, close() {} };
  peer.watchChannel(channel);
  channel.onmessage({ data: new ArrayBuffer(WINDOW + CHUNK + 4097) });
  assert.equal(peer.closed, true);
  assert.match(events.at(-1).reason, /receive window/);
});
