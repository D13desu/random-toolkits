import http from 'node:http';
import { randomBytes, createHash, createHmac, timingSafeEqual } from 'node:crypto';
import { isIP } from 'node:net';
import { pathToFileURL } from 'node:url';
import { validateSignal, INVITE_MS } from '../protocol.mjs';
import { iceConfiguration, DEFAULT_TURN_URLS } from '../ice-config.mjs';

const MAX_BODY = 128 * 1024;
const token = () => randomBytes(32).toString('base64url');
const digest = value => createHash('sha256').update(value).digest();
const matches = (value, hash) => typeof value === 'string' && value.length <= 1024 && !!hash && timingSafeEqual(digest(value), hash);
const fail = (status, message) => Object.assign(Error(message), { status });
const bounded = (value, fallback, min, max) => {
  const number = value === undefined ? fallback : Number(value);
  if (!Number.isInteger(number) || number < min || number > max) throw Error('Invalid signalling service numeric setting.');
  return number;
};
function readJSON(req) {
  if (req.headers['content-type']?.split(';')[0].trim() !== 'application/json') throw fail(415, 'JSON content required.');
  if (Number(req.headers['content-length']) > MAX_BODY) { req.resume(); throw fail(413, 'Request too large.'); }
  return new Promise((resolve, reject) => {
    let chunks = [], size = 0, done = false;
    req.on('data', chunk => {
      if (done) return;
      size += chunk.length;
      if (size > MAX_BODY) { done = true; chunks = []; reject(fail(413, 'Request too large.')); }
      else chunks.push(chunk);
    });
    req.once('end', () => {
      if (done) return;
      done = true;
      try { resolve(JSON.parse(Buffer.concat(chunks).toString('utf8'))); }
      catch { reject(fail(400, 'Invalid JSON.')); }
    });
    req.once('error', () => { if (!done) { done = true; reject(fail(400, 'Request interrupted.')); } });
  });
}

export function createSignallingService(options = {}) {
  if (options.createKey !== undefined && (typeof options.createKey !== 'string' || options.createKey.length > 1024 || /[\r\n]/.test(options.createKey)))
    throw Error('CREATE_KEY must be a single-line string of at most 1024 characters.');
  const origins = new Set(options.origins || ['https://tools.d0xd.com']);
  for (const origin of origins) {
    const url = new URL(origin);
    if (url.origin !== origin || !['https:', 'http:'].includes(url.protocol)) throw Error('Allowed origins must be exact HTTP(S) origins.');
  }
  const now = options.now || Date.now;
  const maxRooms = bounded(options.maxRooms, 200, 1, 2000);
  const createLimit = bounded(options.createLimit, 6, 1, 1000);
  const perIPRooms = bounded(options.perIPRooms, 10, 1, 100);
  const waitMs = bounded(options.waitMs, 15000, 1, 20000);
  const turnTTL = bounded(options.turnTTL, 3600, 600, 86400);
  const createKeyHash = options.createKey ? digest(options.createKey) : null;
  const turnSecret = options.turnSecret || '';
  const turnURLs = options.turnURLs || DEFAULT_TURN_URLS;
  if (turnSecret) {
    iceConfiguration(false, { enabled: true, urls: turnURLs, username: 'validation', credential: 'validation' });
    if (!createKeyHash && !options.allowPublicTurn) throw Error('TURN issuance requires CREATE_KEY or explicit ALLOW_PUBLIC_TURN=true with operator-enforced relay quotas.');
  }
  const rooms = new Map(), rates = new Map();
  const send = (res, status, value) => {
    if (res.destroyed || res.writableEnded) return;
    res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8' });
    res.end(value === undefined ? undefined : JSON.stringify(value));
  };
  function remove(id) {
    const room = rooms.get(id);
    if (!room) return;
    rooms.delete(id);
    room.wake?.(410);
    room.offer = room.answer = room.ownerHash = room.joinHash = room.receiverHash = null;
  }
  function sweep() {
    for (const [id, room] of rooms) if (room.expires <= now()) remove(id);
    for (const [ip, bucket] of rates) if (bucket.until <= now()) rates.delete(ip);
  }
  function identify(req) {
    const remote = req.socket.remoteAddress || 'unknown';
    if (options.trustProxy && ['127.0.0.1', '::1', '::ffff:127.0.0.1'].includes(remote)) {
      const forwarded = req.headers['x-real-ip'];
      if (typeof forwarded === 'string' && isIP(forwarded)) return forwarded;
    }
    return remote;
  }
  function limit(ip, creating) {
    let bucket = rates.get(ip);
    if (!bucket || bucket.until <= now()) {
      if (rates.size >= 4096) { sweep(); if (rates.size >= 4096) throw fail(503, 'Service busy.'); }
      bucket = { until: now() + 60000, requests: 0, creates: 0 };
      rates.set(ip, bucket);
    }
    if (++bucket.requests > 240 || (creating && ++bucket.creates > createLimit)) throw fail(429, 'Too many requests. Try again later.');
  }
  function turn() {
    if (!turnSecret) return null;
    const username = `${Math.floor(now() / 1000) + turnTTL}:${randomBytes(12).toString('hex')}`;
    return { enabled: true, urls: turnURLs, username,
      credential: createHmac('sha1', turnSecret).update(username).digest('base64'), relayOnly: false };
  }
  function ownerPoll(req, res, room) {
    if (room.answer) return send(res, 200, { answer: room.answer });
    if (room.wake) throw fail(409, 'An answer request is already pending.');
    let timer;
    const wake = status => {
      if (room.wake !== wake) return;
      room.wake = null; clearTimeout(timer);
      if (status === 200) send(res, 200, { answer: room.answer });
      else send(res, status, status === 410 ? { error: 'Invite unavailable. Create a fresh invite.' } : undefined);
    };
    room.wake = wake;
    timer = setTimeout(() => wake(204), Math.min(waitMs, Math.max(1, room.expires - now())));
    res.once('close', () => { if (room.wake === wake) { room.wake = null; clearTimeout(timer); } });
  }
  const server = http.createServer(async (req, res) => {
    res.setHeader('Cache-Control', 'no-store'); res.setHeader('Pragma', 'no-cache');
    res.setHeader('X-Content-Type-Options', 'nosniff'); res.setHeader('Referrer-Policy', 'no-referrer');
    res.setHeader('Content-Security-Policy', "default-src 'none'; frame-ancestors 'none'");
    res.setHeader('Vary', 'Origin');
    try {
      const path = new URL(req.url, 'http://localhost').pathname;
      if (path === '/health' && req.method === 'GET') return send(res, 200, { ok: true });
      const origin = req.headers.origin;
      if (!origins.has(origin)) throw fail(403, 'Origin not allowed.');
      res.setHeader('Access-Control-Allow-Origin', origin);
      if (req.method === 'OPTIONS') {
        res.setHeader('Access-Control-Allow-Methods', 'GET, POST, PUT, DELETE, OPTIONS');
        res.setHeader('Access-Control-Allow-Headers', 'Authorization, Content-Type');
        res.setHeader('Access-Control-Max-Age', '600');
        return send(res, 204);
      }
      const ip = identify(req), creating = path === '/v1/rooms' && req.method === 'POST';
      limit(ip, creating); sweep();
      const auth = req.headers.authorization?.match(/^Bearer ([^\r\n]{1,1024})$/)?.[1];
      if (creating) {
        if (createKeyHash && !matches(auth, createKeyHash)) throw fail(401, 'Invite creation key required.');
        const body = await readJSON(req);
        if (!body || Object.keys(body).length) throw fail(400, 'Invalid room request.');
        if (rooms.size >= maxRooms || [...rooms.values()].filter(room => room.ip === ip).length >= perIPRooms) throw fail(503, 'Service busy.');
        const id = randomBytes(16).toString('hex'), owner = token(), join = token(), expires = now() + INVITE_MS;
        rooms.set(id, { ip, expires, ownerHash: digest(owner), joinHash: digest(join), receiverHash: null, offer: null, answer: null, wake: null });
        return send(res, 201, { id, owner, join, expires, turn: turn() });
      }
      const match = path.match(/^\/v1\/rooms\/([a-f0-9]{32})(?:\/(offer|join|answer))?$/);
      if (!match) throw fail(404, 'Not found.');
      const [, id, action] = match, room = rooms.get(id);
      if (!room) throw fail(410, 'Invite unavailable. Create a fresh invite.');
      const owner = matches(auth, room.ownerHash), receiver = matches(auth, room.receiverHash);
      if (req.method === 'DELETE' && !action) {
        if (!owner && !receiver) throw fail(404, 'Invite unavailable.');
        remove(id); return send(res, 204);
      }
      if (action === 'offer' && req.method === 'PUT' && owner) {
        if (room.offer) throw fail(409, 'Offer already published.');
        const body = await readJSON(req);
        let offer;
        try { offer = validateSignal(body, now()); } catch { throw fail(400, 'Invalid session description.'); }
        if (rooms.get(id) !== room || room.offer || offer.type !== 'offer' || offer.expires !== room.expires) throw fail(400, 'Invalid offer lifetime, type or state.');
        room.offer = offer; return send(res, 204);
      }
      if (action === 'join' && req.method === 'POST' && matches(auth, room.joinHash)) {
        await readJSON(req);
        // Recheck after the asynchronous body read: simultaneous claims must
        // never both receive the offer or TURN credentials.
        if (rooms.get(id) !== room || room.expires <= now() || !matches(auth, room.joinHash) || !room.offer) throw fail(409, 'Invite unavailable. Create a fresh invite.');
        const receiverToken = token(); room.joinHash = null; room.receiverHash = digest(receiverToken);
        return send(res, 200, { id, receiver: receiverToken, expires: room.expires, offer: room.offer, turn: turn() });
      }
      if (action === 'answer' && req.method === 'PUT' && receiver) {
        if (room.answer || !room.offer) throw fail(409, 'Answer unavailable.');
        const body = await readJSON(req);
        let answer;
        try { answer = validateSignal(body, now()); } catch { throw fail(400, 'Invalid session description.'); }
        if (rooms.get(id) !== room || room.answer || answer.type !== 'answer' || answer.id !== room.offer.id || answer.expires !== room.expires || answer.stun !== room.offer.stun)
          throw fail(400, 'Answer does not match the offer.');
        room.answer = answer; room.wake?.(200); return send(res, 204);
      }
      if (action === 'answer' && req.method === 'GET' && owner) return ownerPoll(req, res, room);
      throw fail(404, 'Invite unavailable.');
    } catch (error) {
      const status = error.status || 500;
      if (status === 429) res.setHeader('Retry-After', '60');
      if (status === 413) res.shouldKeepAlive = false;
      send(res, status, { error: error.status ? error.message : 'Signalling service error.' });
    }
  });
  server.requestTimeout = 15000; server.headersTimeout = 10000; server.keepAliveTimeout = 5000;
  server.maxHeadersCount = 32; server.maxConnections = 512;
  const interval = setInterval(sweep, 15000); interval.unref();
  return { server, async stop() {
    clearInterval(interval); for (const id of rooms.keys()) remove(id);
    await new Promise(resolve => { server.close(resolve); server.closeAllConnections(); });
  } };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const service = createSignallingService({ origins: (process.env.ALLOWED_ORIGINS || 'https://tools.d0xd.com').split(','),
    createKey: process.env.CREATE_KEY, turnSecret: process.env.TURN_SECRET, turnURLs: process.env.TURN_URLS,
    turnTTL: process.env.TURN_TTL_SECONDS, allowPublicTurn: process.env.ALLOW_PUBLIC_TURN === 'true', trustProxy: process.env.TRUST_PROXY === 'true',
    maxRooms: process.env.MAX_ROOMS, createLimit: process.env.CREATE_LIMIT, perIPRooms: process.env.PER_IP_ROOMS });
  const port = bounded(process.env.PORT, 8787, 1, 65535), host = process.env.HOST || '127.0.0.1';
  service.server.listen(port, host, () => process.stdout.write('Signalling service listening. Request bodies and credentials are not logged.\n'));
  for (const signal of ['SIGINT', 'SIGTERM']) process.once(signal, () => { service.stop().then(() => process.exit(0)); });
}
