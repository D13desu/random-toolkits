import { test } from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createSignallingService } from '../transfer/signalling/server.mjs';
import { SignallingClient, roomFragment, parseRoomLink } from '../transfer/signalling.mjs';
import { VERSION, INVITE_MS, randomId } from '../transfer/protocol.mjs';

const origin = 'https://tools.d0xd.com';
function offer(expires) {
  return { v: VERSION, id: randomId(), expires, stun: false, type: 'offer',
    sdp: `v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=fingerprint:sha-256 ${Array(32).fill('AA').join(':')}\r\na=sctp-port:5000\r\n` };
}
async function fixture(t, options = {}) {
  const service = createSignallingService({ origins: [origin], waitMs: 100, ...options });
  service.server.listen(0, '127.0.0.1'); await once(service.server, 'listening');
  const base = `http://127.0.0.1:${service.server.address().port}`, requests = [];
  const fetcher = (url, init) => {
    requests.push({ url, method: init.method, credentials: init.credentials, redirect: init.redirect, referrerPolicy: init.referrerPolicy });
    return fetch(url, { ...init, headers: { ...init.headers, Origin: origin } });
  };
  const owner = new SignallingClient({ base, fetcher }), receiver = new SignallingClient({ base, fetcher });
  t.after(async () => { owner.close(); receiver.close(); await service.stop(); });
  const api = (path, method = 'GET', bearer, body, customOrigin = origin) => fetch(base + path, { method,
    headers: { Origin: customOrigin, ...(bearer ? { Authorization: `Bearer ${bearer}` } : {}), ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body) });
  return { service, base, owner, receiver, api, requests };
}
test('one link exchanges a validated offer and answer, then deletes metadata without file data', async t => {
  const f = await fixture(t), room = await f.owner.create();
  const signal = offer(room.expires); await f.owner.publish(signal);
  const fragment = roomFragment(room);
  assert.ok(fragment.length < 150);
  const invite = parseRoomLink('https://tools.d0xd.com/transfer/' + fragment);
  const joined = await f.receiver.join(invite);
  assert.deepEqual(joined.offer, signal); assert.equal(joined.turn, null);
  const waiting = f.owner.waitAnswer(), answer = { ...signal, type: 'answer' };
  await f.receiver.answer(answer); assert.deepEqual(await waiting, answer);
  f.receiver.finish();
  assert.equal((await f.api(`/v1/rooms/${room.id}/answer`, 'GET', room.owner)).status, 200);
  f.owner.finish();
  for (let n = 0; n < 20; n++) {
    if ((await f.api(`/v1/rooms/${room.id}/answer`, 'GET', room.owner)).status === 410) break;
    if (n === 19) assert.fail('Room metadata not deleted');
  }
  for (const request of f.requests) {
    assert.ok(!request.url.includes(room.owner) && !request.url.includes(room.join));
    assert.equal(request.credentials, 'omit'); assert.equal(request.redirect, 'error'); assert.equal(request.referrerPolicy, 'no-referrer');
  }
});
test('simultaneous receiver claims admit exactly one receiver', async t => {
  const f = await fixture(t), room = await f.owner.create(); await f.owner.publish(offer(room.expires));
  const results = await Promise.all([f.api(`/v1/rooms/${room.id}/join`, 'POST', room.join, {}), f.api(`/v1/rooms/${room.id}/join`, 'POST', room.join, {})]);
  assert.equal(results.filter(r => r.status === 200).length, 1);
  assert.equal(results.filter(r => [404, 409].includes(r.status)).length, 1);
  assert.equal((await f.api(`/v1/rooms/${room.id}/join`, 'POST', room.join, {})).status, 404);
});
test('owner and receiver capabilities are role-separated and answers cannot be replaced', async t => {
  const f = await fixture(t), room = await f.owner.create(), signal = offer(room.expires);
  await f.owner.publish(signal);
  assert.equal((await f.api(`/v1/rooms/${room.id}/offer`, 'PUT', room.owner, signal)).status, 409);
  const joined = await f.receiver.join(parseRoomLink(roomFragment(room)));
  const receiverToken = joined.receiver, answer = { ...signal, type: 'answer' };
  assert.equal((await f.api(`/v1/rooms/${room.id}/answer`, 'PUT', room.owner, answer)).status, 404);
  assert.equal((await f.api(`/v1/rooms/${room.id}/answer`, 'GET', receiverToken)).status, 404);
  assert.equal((await f.api(`/v1/rooms/${room.id}/answer`, 'PUT', receiverToken, { ...answer, id: randomId() })).status, 400);
  await f.receiver.answer(answer);
  assert.equal((await f.api(`/v1/rooms/${room.id}/answer`, 'PUT', receiverToken, answer)).status, 409);
  assert.equal((await f.api(`/v1/rooms/${room.id}`, 'DELETE', room.join)).status, 404);
});
test('expiry and cancellation wake pending polls and require a fresh invite', async t => {
  let time = Date.now();
  const f = await fixture(t, { now: () => time, waitMs: 20000 }), room = await f.owner.create();
  await f.owner.publish(offer(room.expires));
  const pending = new Promise(resolve => {
    function observe(req) {
      if (req.method === 'GET' && req.url.endsWith('/answer')) { f.service.server.removeListener('request', observe); resolve(); }
    }
    f.service.server.on('request', observe);
  });
  const poll = assert.rejects(() => f.owner.waitAnswer(), /expired|unavailable/i);
  await pending;
  time += INVITE_MS + 1;
  assert.equal((await f.api('/v1/rooms', 'POST', undefined, {})).status, 201);
  await poll;
  assert.equal((await f.api(`/v1/rooms/${room.id}/join`, 'POST', room.join, {})).status, 410);
});
test('client cancellation aborts pending requests and removes owned rooms', async t => {
  const f = await fixture(t, { waitMs: 20000 }), room = await f.owner.create(); await f.owner.publish(offer(room.expires));
  const poll = assert.rejects(() => f.owner.waitAnswer(), /cancelled/);
  f.owner.close(); await poll;
  for (let n = 0; n < 20; n++) {
    const response = await f.api(`/v1/rooms/${room.id}/answer`, 'GET', room.owner);
    if (response.status === 410) break;
    if (n === 19) assert.fail('Cancelled room still present');
  }
});
test('origins, body sizes, resource limits and sender creation keys are enforced', async t => {
  const f = await fixture(t, { createKey: 'synthetic-key', maxRooms: 1 });
  assert.equal((await f.api('/v1/rooms', 'POST', 'synthetic-key', {}, 'https://untrusted.invalid')).status, 403);
  assert.equal((await f.api('/v1/rooms', 'POST', undefined, {})).status, 401);
  const huge = await f.api('/v1/rooms', 'POST', 'synthetic-key', { text: 'a'.repeat(130 * 1024) });
  assert.equal(huge.status, 413);
  const room = await f.owner.create('synthetic-key');
  assert.equal((await f.api('/v1/rooms', 'POST', 'synthetic-key', {})).status, 503);
  const health = await fetch(f.base + '/health'); assert.deepEqual(await health.json(), { ok: true });
  assert.equal((await f.api('/.env')).status, 404);
  const noStore = await f.api(`/v1/rooms/${room.id}/answer`, 'GET', 'wrong');
  assert.equal(noStore.headers.get('cache-control'), 'no-store');
  assert.equal(noStore.headers.get('access-control-allow-origin'), origin);
});
test('creation rate limits cannot be bypassed with untrusted X-Real-IP headers', async t => {
  const f = await fixture(t, { createLimit: 1 }); await f.owner.create();
  const response = await fetch(f.base + '/v1/rooms', { method: 'POST', headers: { Origin: origin, 'Content-Type': 'application/json', 'X-Real-IP': '192.0.2.10' }, body: '{}' });
  assert.equal(response.status, 429); assert.equal(response.headers.get('retry-after'), '60');
});
test('REST relay credentials require explicit protection and never expose the shared secret', async t => {
  assert.throws(() => createSignallingService({ turnSecret: 'synthetic-rest-secret' }), /requires CREATE_KEY/);
  const f = await fixture(t, { turnSecret: 'synthetic-rest-secret', createKey: 'synthetic-key' });
  const room = await f.owner.create('synthetic-key'); await f.owner.publish(offer(room.expires));
  const joined = await f.receiver.join(parseRoomLink(roomFragment(room)));
  assert.equal(room.turn.enabled, true); assert.equal(joined.turn.enabled, true);
  assert.notEqual(room.turn.username, joined.turn.username); assert.notEqual(room.turn.credential, joined.turn.credential);
  assert.match(room.turn.username, /^\d+:[a-f0-9]{24}$/);
  assert.match(room.turn.credential, /^[A-Za-z0-9+/]{27}=$/);
  assert.ok(!JSON.stringify(room).includes('synthetic-rest-secret'));
  assert.ok(!JSON.stringify(joined).includes('synthetic-rest-secret'));
  const request = f.requests.find(r => r.url.endsWith('/offer'));
  assert.ok(!request.url.includes(room.turn.username));
});
test('room links validate expiry, shape and scope without including SDP or TURN credentials', () => {
  const room = { id: randomId(), join: 'a'.repeat(43), expires: Date.now() + INVITE_MS };
  assert.deepEqual(parseRoomLink(roomFragment(room)), room);
  for (const input of ['#room=x', roomFragment(room).replace(room.join, 'x'), '#room=' + 'x'.repeat(3000)])
    assert.throws(() => parseRoomLink(input));
  assert.throws(() => roomFragment({ ...room, expires: Date.now() - 1 }), /expired/);
  assert.throws(() => new SignallingClient({ base: 'http://example.invalid' }), /HTTPS/);
  assert.throws(() => new SignallingClient({ base: 'https://user:pass@example.invalid' }), /HTTPS/);
});
test('malformed/oversized service responses, HTTP errors and timeouts are readable failures', async t => {
  for (const body of ['not json', JSON.stringify({ id: 'bad' }), 'a'.repeat(300 * 1024)]) {
    const client = new SignallingClient({ fetcher: async () => new Response(body) });
    await assert.rejects(() => client.create(), /invalid|exceeds/); client.close();
  }
  const denied = new SignallingClient({ fetcher: async () => new Response('', { status: 401 }) });
  await assert.rejects(() => denied.create(), /creation key/); denied.close();
  const f = await fixture(t, { waitMs: 1000 }), room = await f.owner.create(); await f.owner.publish(offer(room.expires));
  f.owner.timeout = 20;
  await assert.rejects(() => f.owner.waitAnswer(), /timed out/);
});
