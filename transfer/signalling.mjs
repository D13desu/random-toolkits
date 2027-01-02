import { INVITE_MS, validateSignal } from './protocol.mjs?v=8';
import { iceConfiguration } from './ice-config.mjs?v=8';

export const SIGNAL_URL = 'https://signal.d0xd.com';
const MAX_REPLY = 256 * 1024;
const idPattern = /^[a-f0-9]{32}$/;
const tokenPattern = /^[A-Za-z0-9_-]{43}$/;
function expiry(value) {
  if (!Number.isSafeInteger(value) || value <= Date.now() || value > Date.now() + INVITE_MS + 30000)
    throw Error('Invite expired or device clock differs. Ask for a fresh invite.');
  return value;
}
function validateRoom(value, role) {
  if (!value || !idPattern.test(value.id) || !tokenPattern.test(value[role])) throw Error('Pairing service returned an invalid room.');
  return { id: value.id, [role]: value[role], expires: expiry(value.expires) };
}
function relay(value) {
  if (value === null || value === undefined) return null;
  if (value.enabled !== true) throw Error('Pairing service returned invalid relay settings.');
  iceConfiguration(false, value);
  return { enabled: true, urls: value.urls, username: value.username, credential: value.credential, relayOnly: false };
}
export function roomFragment(room) {
  validateRoom(room, 'join');
  return `#room=${room.id}.${room.join}.${room.expires}`;
}
export function parseRoomLink(input) {
  if (typeof input !== 'string' || input.length > 2048) throw Error('Invalid invite link.');
  let fragment = input.trim();
  if (/^https?:\/\//i.test(fragment)) fragment = new URL(fragment).hash;
  const match = fragment.match(/^#room=([a-f0-9]{32})\.([A-Za-z0-9_-]{43})\.(\d{13})$/);
  if (!match) throw Error('Paste a single-link invite, or use advanced manual pairing for an old reply-code invite.');
  return { id: match[1], join: match[2], expires: expiry(Number(match[3])) };
}
async function jsonReply(response) {
  const reader = response.body?.getReader();
  if (!reader) throw Error('Pairing service returned an empty reply.');
  let size = 0;
  const chunks = [];
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > MAX_REPLY) { await reader.cancel(); throw Error('Pairing service reply exceeds the supported size.'); }
    chunks.push(value);
  }
  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.byteLength; }
  try { return JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes)); }
  catch { throw Error('Pairing service returned an invalid reply.'); }
}

export class SignallingClient {
  constructor({ base = SIGNAL_URL, fetcher = globalThis.fetch, timeout = 25000 } = {}) {
    const url = new URL(base);
    if ((url.protocol !== 'https:' && !(url.protocol === 'http:' && ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname))) || url.username || url.password || url.search || url.hash)
      throw Error('Pairing service must use HTTPS.');
    this.base = url.href.replace(/\/$/, ''); this.fetcher = fetcher.bind(globalThis); this.timeout = timeout;
    this.abort = new AbortController(); this.closed = false; this.room = null;
  }
  async request(path, method, bearer, body, independent = false) {
    if (this.closed && !independent) throw Error('Pairing cancelled.');
    const scope = new AbortController();
    const cancel = () => scope.abort();
    if (!independent) this.abort.signal.addEventListener('abort', cancel, { once: true });
    const timer = setTimeout(() => scope.abort(), independent ? 3000 : this.timeout);
    const headers = {};
    if (bearer) headers.Authorization = `Bearer ${bearer}`;
    if (body !== undefined) headers['Content-Type'] = 'application/json';
    try {
      const response = await this.fetcher(this.base + path, { method, headers,
        body: body === undefined ? undefined : JSON.stringify(body), signal: scope.signal,
        credentials: 'omit', cache: 'no-store', redirect: 'error', referrerPolicy: 'no-referrer' });
      if (response.status === 204) return null;
      if (!response.ok) {
        await response.body?.cancel();
        const messages = { 401: 'This service requires an invite creation key.', 403: 'The service does not allow this website origin.',
          404: 'Invite unavailable or already used. Ask for a fresh invite.', 409: 'Invite already used or pairing state changed. Create a fresh invite.',
          410: 'Invite expired or cancelled. Ask for a fresh invite.', 429: 'Pairing rate limit reached. Wait before creating another invite.',
          503: 'Pairing service is busy. Try again later.' };
        throw Error(messages[response.status] || `Pairing service request failed (HTTP ${response.status}).`);
      }
      return await jsonReply(response);
    } catch (error) {
      if (scope.signal.aborted) throw Error(this.closed ? 'Pairing cancelled.' : 'Pairing service timed out. Create a fresh invite or use advanced manual pairing.');
      if (error instanceof TypeError) throw Error('Cannot reach the pairing service. Check HTTPS availability or use advanced manual pairing.');
      throw error;
    } finally { clearTimeout(timer); this.abort.signal.removeEventListener('abort', cancel); }
  }
  async create(key = '') {
    const value = await this.request('/v1/rooms', 'POST', key, {});
    const room = validateRoom(value, 'owner');
    if (!tokenPattern.test(value.join)) throw Error('Pairing service returned an invalid invite.');
    this.remember(room);
    return { ...room, join: value.join, turn: relay(value.turn) };
  }
  async publish(offer) {
    const room = this.room;
    if (!room?.owner) throw Error('Create a room before publishing an offer.');
    const signal = validateSignal(offer);
    if (signal.type !== 'offer' || signal.expires !== room.expires) throw Error('Offer does not match the invite lifetime.');
    await this.request(`/v1/rooms/${room.id}/offer`, 'PUT', room.owner, signal);
  }
  async join(invite) {
    validateRoom(invite, 'join');
    const value = await this.request(`/v1/rooms/${invite.id}/join`, 'POST', invite.join, {});
    const room = validateRoom(value, 'receiver');
    this.remember(room);
    const offer = validateSignal(value.offer);
    if (room.id !== invite.id || room.expires !== invite.expires || offer.type !== 'offer' || offer.expires !== room.expires)
      throw Error('Pairing service returned a mismatched offer.');
    return { ...room, offer, turn: relay(value.turn) };
  }
  remember(room) {
    if (this.closed) {
      this.request(`/v1/rooms/${room.id}`, 'DELETE', room.owner || room.receiver, undefined, true).catch(() => {});
      throw Error('Pairing cancelled.');
    }
    this.room = room;
  }
  async answer(signal) {
    const room = this.room;
    if (!room?.receiver) throw Error('Join an invite before sending an answer.');
    const answer = validateSignal(signal);
    if (answer.type !== 'answer' || answer.expires !== room.expires) throw Error('Answer does not match the invite lifetime.');
    await this.request(`/v1/rooms/${room.id}/answer`, 'PUT', room.receiver, answer);
  }
  async waitAnswer() {
    const room = this.room;
    if (!room?.owner) throw Error('Create an invite before waiting for a receiver.');
    while (!this.closed) {
      expiry(room.expires);
      const value = await this.request(`/v1/rooms/${room.id}/answer`, 'GET', room.owner);
      if (!value) continue;
      const answer = validateSignal(value.answer);
      if (answer.type !== 'answer' || answer.expires !== room.expires) throw Error('Pairing service returned a mismatched answer.');
      return answer;
    }
    throw Error('Pairing cancelled.');
  }
  finish() {
    const room = this.room;
    // The owner deletes metadata only after receiving/applying the answer.
    // A receiver must not delete an answer before the owner can fetch it.
    if (room?.owner) this.request(`/v1/rooms/${room.id}`, 'DELETE', room.owner, undefined, true).catch(() => {});
    this.room = null; this.closed = true; this.abort.abort();
  }
  close() {
    if (this.closed) return;
    const room = this.room;
    this.room = null; this.closed = true; this.abort.abort();
    if (room) this.request(`/v1/rooms/${room.id}`, 'DELETE', room.owner || room.receiver, undefined, true).catch(() => {});
  }
}
