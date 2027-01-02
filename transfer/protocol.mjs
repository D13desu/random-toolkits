// Static signalling and bounded data-channel protocol. No network or storage access.
// Number-safe byte counts, rather than a practical disk-transfer size ceiling.
export const MAX_FILE = Number.MAX_SAFE_INTEGER;
export const MEMORY_LIMIT = 100 * 1024 * 1024;
export const CHUNK = 16 * 1024;
export const READ_BLOCK = 1024 * 1024;
export const WINDOW = 4 * 1024 * 1024;
export const ACK_INTERVAL = 256 * 1024;
export const FINAL_SAVE_TIMEOUT_MS = 10 * 60 * 1000;
export const RECEIPT_WAIT_MS = FINAL_SAVE_TIMEOUT_MS + 60000;
export const VERSION = 3;
export const MAX_BATCH_FILES = 1000;
export const MAX_CONTROL_TEXT = 512 * 1024;
export const MAX_CODE = 96 * 1024;
export const INVITE_MS = 10 * 60 * 1000;
export const STUN = 'stun:stun.l.google.com:19302';

export function randomId() {
  return Array.from(crypto.getRandomValues(new Uint8Array(16)), x => x.toString(16).padStart(2, '0')).join('');
}
export function fingerprint(sdp) {
  const found = [...sdp.matchAll(/^a=fingerprint:sha-256 ([0-9A-Fa-f:]+)\r?$/gm)].map(x => x[1].toUpperCase());
  if (!found.length || !found.every(x => x === found[0]) || !/^([0-9A-F]{2}:){31}[0-9A-F]{2}$/.test(found[0]))
    throw Error('A single SHA-256 WebRTC certificate fingerprint is required.');
  return found[0];
}
export function validateSignal(value, now = Date.now()) {
  if (value && value.v !== VERSION) throw Error('Unsupported transfer version. Refresh both browsers and create a fresh invite.');
  if (!value || value.v !== VERSION || !/^[a-f0-9]{32}$/.test(value.id) ||
      !['offer', 'answer'].includes(value.type) || typeof value.stun !== 'boolean' ||
      !Number.isSafeInteger(value.expires) || value.expires <= now || value.expires > now + INVITE_MS + 30000)
    throw Error('Invalid or expired connection code. Create a fresh invite; check both device clocks.');
  if (typeof value.sdp !== 'string' || value.sdp.length > 60000 || !value.sdp.startsWith('v=0\r\n') ||
      (value.sdp.match(/^m=/gm) || []).length !== 1 || !/^m=application /m.test(value.sdp) ||
      !/^a=sctp-port:\d+\r?$/m.test(value.sdp)) throw Error('Invalid data-channel session description.');
  fingerprint(value.sdp);
  return { v: VERSION, id: value.id, expires: value.expires, type: value.type, sdp: value.sdp, stun: value.stun };
}
export function encodeSignal(value) {
  const bytes = new TextEncoder().encode(JSON.stringify(validateSignal(value)));
  const code = btoa(Array.from(bytes, x => String.fromCharCode(x)).join('')).replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/, '');
  if (code.length > MAX_CODE) throw Error('Connection code exceeds the supported size.');
  return code;
}
export function decodeSignal(input, now = Date.now()) {
  if (typeof input !== 'string' || input.length > MAX_CODE + 2048) throw Error('Connection code is too large.');
  let code = input.trim();
  if (/^https?:\/\//i.test(code)) {
    const url = new URL(code);
    if (!url.hash.startsWith('#invite=')) throw Error('The link has no transfer invite.');
    code = url.hash.slice(8);
  } else if (code.startsWith('#invite=')) code = code.slice(8);
  if (!code || code.length > MAX_CODE || !/^[A-Za-z0-9_-]+$/.test(code)) throw Error('Invalid connection code.');
  try {
    const bytes = Uint8Array.from(atob(code.replaceAll('-', '+').replaceAll('_', '/')), x => x.charCodeAt(0));
    return validateSignal(JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes)), now);
  } catch (error) { throw Error(`Cannot read connection code: ${error.message}`); }
}
export async function pairingCheck(offer, answer) {
  const input = JSON.stringify([offer.id, fingerprint(offer.sdp), fingerprint(answer.sdp)]);
  const hash = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(input)));
  return Array.from(hash, x => x.toString(16).padStart(2, '0')).join('').match(/.{1,8}/g).join(' ');
}
export function safeName(name) {
  const cleaned = String(name).split(/[\\/]/).pop().replace(/[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/g, '').replace(/[<>:"|?*]/g, '_').replace(/[. ]+$/, '').slice(0, 200);
  return cleaned && !/^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)/i.test(cleaned) ? cleaned : 'received-file';
}
export function parseControl(text) {
  if (typeof text !== 'string' || text.length > MAX_CONTROL_TEXT) throw Error('Invalid control message size.');
  const value = JSON.parse(text);
  if (!value || !['file', 'accept', 'ack', 'done', 'received', 'batch', 'batch-start', 'batch-item', 'batch-end', 'batch-accept'].includes(value.kind) || !/^[a-f0-9]{32}$/.test(value.id))
    throw Error('Invalid transfer message.');
  if (value.kind === 'batch') {
    if (!Array.isArray(value.items) || value.items.length < 2 || value.items.length > MAX_BATCH_FILES) throw Error(`Choose between 2 and ${MAX_BATCH_FILES} files per batch.`);
    const ids = new Set([value.id]), names = new Set();
    let size = 0;
    const items = value.items.map(item => {
      const file = parseControl(JSON.stringify({ ...item, kind: 'file' }));
      const nameKey = file.name.normalize('NFC').toUpperCase();
      if (ids.has(file.id) || names.has(nameKey)) throw Error('Duplicate file identity or destination name in batch.');
      ids.add(file.id); names.add(nameKey); size += file.size;
      if (!Number.isSafeInteger(size)) throw Error('Batch byte count exceeds the safe counter range.');
      return { id: file.id, name: file.name, size: file.size };
    });
    return { kind: 'batch', id: value.id, items, size };
  }
  if (text.length > 2048) throw Error('Invalid control message size.');
  if (value.kind === 'batch-start') {
    if (!Number.isInteger(value.count) || value.count < 2 || value.count > MAX_BATCH_FILES) throw Error('Invalid batch file count.');
    return { kind: value.kind, id: value.id, count: value.count };
  }
  if (value.kind === 'batch-item') {
    const item = parseControl(JSON.stringify({ ...value.item, kind: 'file' }));
    return { kind: value.kind, id: value.id, item: { id: item.id, name: item.name, size: item.size } };
  }
  if (value.kind === 'file') {
    if (typeof value.name !== 'string' || !value.name.length || value.name.length > 255 ||
        !Number.isSafeInteger(value.size) || value.size < 0 || value.size > MAX_FILE)
      throw Error('Invalid file details or file size cannot be represented safely by this browser.');
    return { kind: 'file', id: value.id, name: safeName(value.name), size: value.size };
  }
  if (value.kind === 'ack') {
    if (!Number.isSafeInteger(value.bytes) || value.bytes < 0 || value.bytes > MAX_FILE) throw Error('Invalid byte acknowledgement.');
    return { kind: 'ack', id: value.id, bytes: value.bytes };
  }
  return { kind: value.kind, id: value.id };
}
