import { test } from 'node:test';
import assert from 'node:assert/strict';
import { TransferPeer } from '../transfer/peer.mjs';
import { DISCONNECT_GRACE_MS, candidateCounts, selectedRoute, networkFailure } from '../transfer/connection-status.mjs';

function fixture(t) {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const previous = globalThis.RTCPeerConnection, events = [];
  class FakePeer {
    constructor() { this.connectionState = 'connected'; this.iceConnectionState = 'connected'; }
    close() { this.connectionState = this.iceConnectionState = 'closed'; }
    set(state, ice = state) { this.connectionState = state; this.iceConnectionState = ice; this.onconnectionstatechange(); }
  }
  globalThis.RTCPeerConnection = FakePeer;
  const peer = new TransferPeer(event => events.push(event));
  t.after(() => { peer.close(); globalThis.RTCPeerConnection = previous; });
  return { peer, events };
}
test('a transient disconnect preserves the session and waits without aborting the destination', async t => {
  const { peer, events } = fixture(t);
  let aborted = 0, resumed = false;
  peer.pending = { phase: 'receiving', sink: { abort: async () => { aborted++; } } };
  peer.pc.set('disconnected');
  const wait = peer.waitForConnection().then(() => { resumed = true; });
  t.mock.timers.tick(DISCONNECT_GRACE_MS - 1);
  assert.equal(peer.closed, false);
  assert.equal(aborted, 0);
  assert.equal(resumed, false);
  peer.pc.set('connected', 'completed');
  await wait;
  assert.equal(resumed, true);
  assert.equal(peer.closed, false);
  assert.equal(aborted, 0);
  assert.ok(events.some(e => e.kind === 'connection' && e.restored));
  t.mock.timers.tick(DISCONNECT_GRACE_MS);
  assert.equal(peer.closed, false, 'the expired recovery timer must be cancelled');
});
test('duplicate disconnect events do not extend the bounded recovery window', t => {
  const { peer, events } = fixture(t);
  peer.pc.set('disconnected');
  t.mock.timers.tick(10000);
  peer.pc.oniceconnectionstatechange();
  t.mock.timers.tick(5000);
  assert.equal(peer.closed, true);
  assert.match(events.find(e => e.kind === 'closed').reason, /15 seconds/);
  const details = events.filter(e => e.kind === 'diagnostics').at(-1).details;
  assert.deepEqual(details.lastStateBeforeClose, { peer: 'disconnected', ice: 'disconnected' });
  assert.equal(details.endCause, 'disconnected-timeout');
});
test('ICE failure before the file channel opens gets a distinct actionable error', t => {
  const { peer, events } = fixture(t);
  peer.pc.set('connecting', 'failed');
  assert.equal(peer.closed, true);
  const reason = events.find(e => e.kind === 'closed').reason;
  assert.match(reason, /Pairing failed before the file channel opened/);
  assert.match(reason, /TURN relay/);
  assert.match(reason, /no relay is configured/);
});
test('established failure and cancellation during recovery release their waiters and destination', async t => {
  const { peer, events } = fixture(t);
  let aborted = false;
  peer.channelOpened = true;
  peer.pending = { sink: { abort: async () => { aborted = true; } } };
  peer.pc.set('disconnected');
  const waiting = peer.waitForConnection();
  peer.pc.set('failed');
  await assert.rejects(() => waiting, /cancelled/);
  assert.equal(peer.resumptionWaiters.size, 0);
  assert.equal(aborted, true);
  assert.match(events.find(e => e.kind === 'closed').reason, /established connection was lost/);
});
test('new offers and acceptance are blocked while a session is recovering', t => {
  const { peer } = fixture(t);
  peer.pc.set('disconnected');
  assert.throws(() => peer.offerFile({}), /recover/);
  assert.throws(() => peer.accept(), /recover/);
  assert.throws(() => peer.confirm(), /recover/);
});
test('diagnostics retain type counts and route evidence without addresses, passwords or SDP', async t => {
  const { peer, events } = fixture(t);
  peer.pc.localDescription = { sdp: 'a=candidate:1 1 udp 10 192.0.2.55 60000 typ host\r\na=candidate:2 1 udp 10 198.51.100.55 60001 typ srflx\r\na=ice-pwd:private-secret\r\n' };
  peer.pc.remoteDescription = { sdp: 'a=candidate:3 1 udp 10 203.0.113.55 60002 typ host\r\n' };
  peer.pc.getStats = async () => new Map([
    ['transport', { type: 'transport', selectedCandidatePairId: 'pair' }],
    ['pair', { type: 'candidate-pair', localCandidateId: 'local', remoteCandidateId: 'remote' }],
    ['local', { candidateType: 'srflx', protocol: 'udp', address: '198.51.100.55', port: 60001, url: 'stun:secret.example' }],
    ['remote', { candidateType: 'host', address: '203.0.113.55' }]
  ]);
  peer.pc.onicecandidateerror({ errorCode: 701, errorText: 'private-secret 192.0.2.55', url: 'turn:secret.example' });
  await peer.reportDiagnostics();
  const details = events.filter(e => e.kind === 'diagnostics').at(-1).details, text = JSON.stringify(details);
  assert.deepEqual(details.localCandidateTypes, { host: 1, srflx: 1, prflx: 0, relay: 0 });
  assert.deepEqual(details.lastObservedRoute, { evidence: 'selected transport', localType: 'srflx', remoteType: 'host', protocol: 'udp' });
  assert.deepEqual(details.iceErrorCodes, [701]);
  for (const secret of ['192.0.2.55', '198.51.100.55', '203.0.113.55', 'private-secret', 'secret.example', '60001']) assert.ok(!text.includes(secret));
});
test('missing metadata stays unknown and diagnostic history is bounded', async t => {
  const { peer } = fixture(t);
  peer.pc.getStats = async () => { throw Error('Unavailable'); };
  await peer.reportDiagnostics();
  assert.equal(peer.closed, false);
  for (let i = 0; i < 40; i++) peer.pc.set(i % 2 ? 'connected' : 'connecting', i % 2 ? 'connected' : 'checking');
  assert.equal(peer.stateHistory.length, 16);
  assert.equal(candidateCounts(null).host, 0);
  assert.equal(selectedRoute(null), null);
  assert.match(networkFailure('establishment-timeout', false), /60 seconds/);
});
test('Firefox-style closed description getters do not break cleanup or final diagnostics', t => {
  const { peer, events } = fixture(t);
  const description = { sdp: 'a=candidate:1 1 udp 10 192.0.2.55 60000 typ host\r\n' };
  for (const field of ['localDescription', 'remoteDescription']) Object.defineProperty(peer.pc, field, {
    get() { if (this.connectionState === 'closed') throw Error('Peer connection is closed'); return description; }
  });
  assert.doesNotThrow(() => peer.close('Cancelled'));
  const details = events.filter(e => e.kind === 'diagnostics').at(-1).details;
  assert.equal(details.localCandidateTypes.host, 1);
  assert.equal(details.remoteCandidateTypes.host, 1);
  assert.equal(details.closed, true);
});
