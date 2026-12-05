// Pure transformations shared by the UI and tests. No network or storage access.
export function formatJSON(value, compact = false) {
  return JSON.stringify(JSON.parse(value, (_key, item) => {
    if (typeof item === 'number' && (!Number.isFinite(item) || (Number.isInteger(item) && !Number.isSafeInteger(item)))) {
      throw new Error('A number exceeds JavaScript’s safe range. Store large numeric identifiers as strings.');
    }
    return item;
  }), null, compact ? 0 : 2);
}
export function encode(value, mode) {
  switch (mode) {
    case 'base64-encode': {
      const bytes = new TextEncoder().encode(value);
      let binary = '';
      for (const byte of bytes) binary += String.fromCharCode(byte);
      return btoa(binary);
    }
    case 'base64-decode': {
      const binary = atob(value.replace(/\s/g, ''));
      return new TextDecoder('utf-8', { fatal: true }).decode(Uint8Array.from(binary, c => c.charCodeAt(0)));
    }
    case 'url-encode': return encodeURIComponent(value);
    case 'url-decode': return decodeURIComponent(value);
    default: throw new Error('Choose an encoding operation.');
  }
}
export function compareText(before, after) {
  const lines = text => text === '' ? [] : text.replace(/\r\n/g, '\n').split('\n');
  const a = lines(before), b = lines(after);
  if (a.length > 1000 || b.length > 1000) throw new Error('Compare up to 1,000 lines per side.');
  const width = b.length + 1;
  const table = new Uint16Array((a.length + 1) * width);
  for (let i = a.length - 1; i >= 0; i--) {
    for (let j = b.length - 1; j >= 0; j--) {
      table[i * width + j] = a[i] === b[j] ? 1 + table[(i + 1) * width + j + 1]
        : Math.max(table[(i + 1) * width + j], table[i * width + j + 1]);
    }
  }
  const result = [];
  let i = 0, j = 0, added = 0, removed = 0;
  while (i < a.length || j < b.length) {
    if (i < a.length && j < b.length && a[i] === b[j]) { result.push('  ' + a[i++]); j++; }
    else if (i < a.length && (j === b.length || table[(i + 1) * width + j] >= table[i * width + j + 1])) {
      result.push('- ' + a[i++]); removed++;
    } else { result.push('+ ' + b[j++]); added++; }
  }
  return { text: result.join('\n'), added, removed };
}
export function calculateCIDR(value) {
  const match = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})\/(\d{1,2})$/.exec(value.trim());
  if (!match || match.slice(1, 5).some(s => Number(s) > 255 || (s.length > 1 && s[0] === '0')) || Number(match[5]) > 32) {
    throw new Error('Enter an IPv4 address with prefix, for example 192.168.1.10/24.');
  }
  const prefix = Number(match[5]);
  const ip = match.slice(1, 5).reduce((n, octet) => (n << 8n) + BigInt(octet), 0n);
  const mask = (0xffffffffn << BigInt(32 - prefix)) & 0xffffffffn;
  const network = ip & mask, end = network | (0xffffffffn ^ mask);
  const address = n => [24n, 16n, 8n, 0n].map(shift => String((n >> shift) & 255n)).join('.');
  const total = 2 ** (32 - prefix);
  const first = prefix >= 31 ? network : network + 1n;
  const last = prefix >= 31 ? end : end - 1n;
  return {
    Network: `${address(network)}/${prefix}`, 'Subnet mask': address(mask),
    'Address range': `${address(network)} – ${address(end)}`,
    'Usable range': `${address(first)} – ${address(last)}`,
    'Total addresses': String(total), 'Usable addresses': String(prefix >= 31 ? total : total - 2),
    Broadcast: prefix >= 31 ? 'Not applicable (/31 point-to-point or /32 host)' : address(end)
  };
}
export async function hashBytes(bytes, algorithm = 'SHA-256') {
  if (!['SHA-256', 'SHA-384', 'SHA-512'].includes(algorithm)) throw new Error('Unsupported hash algorithm.');
  const digest = await crypto.subtle.digest(algorithm, bytes);
  return Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, '0')).join('');
}

// Timestamp parsing is explicit: never guess seconds/milliseconds or a missing zone.
const DATE_LIMIT = 8640000000000000n;
function epochDate(milliseconds) {
  if (milliseconds < -DATE_LIMIT || milliseconds > DATE_LIMIT) throw new Error('Timestamp is outside the supported date range.');
  return new Date(Number(milliseconds));
}
function calendarParts(value, iso = false) {
  const pattern = iso
    ? /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2})(?:\.(\d{1,3}))?)?(Z|[+-]\d{2}:\d{2})$/i
    : /^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2})(?::(\d{2})(?:\.(\d{1,3}))?)?$/;
  const match = pattern.exec(value);
  if (!match) throw new Error(iso ? 'Use ISO 8601 with Z or an explicit offset, for example 2026-12-05T10:30:00+01:00.' : 'Use YYYY-MM-DD HH:mm:ss, for example 2026-12-05 10:30:00.');
  const parts = match.slice(1, 7).map(part => Number(part || 0)); parts.push(Number((match[7] || '').padEnd(3, '0')));
  if (parts[1] < 1 || parts[1] > 12 || parts[2] < 1 || parts[2] > 31 || parts[3] > 23 || parts[4] > 59 || parts[5] > 59) throw new Error('Invalid calendar date or time.');
  // UTC validation avoids JavaScript's silent calendar rollover and year 0–99 shortcuts.
  const date = new Date(0); date.setUTCFullYear(parts[0], parts[1] - 1, parts[2]); date.setUTCHours(...parts.slice(3));
  if (date.getUTCFullYear() !== parts[0] || date.getUTCMonth() + 1 !== parts[1] || date.getUTCDate() !== parts[2]) throw new Error('Invalid calendar date or time.');
  return { parts, date, zone: match[8] };
}
function localMatches(date, parts) {
  return [date.getFullYear(), date.getMonth() + 1, date.getDate(), date.getHours(), date.getMinutes(), date.getSeconds(), date.getMilliseconds()].every((part, index) => part === parts[index]);
}
export function parseTimestamp(value, mode) {
  if (value.length > 128) throw new Error('Enter one timestamp or calendar date/time (up to 128 characters).');
  value = value.trim();
  if (mode === 'unix-ms') {
    if (!/^[+-]?\d+$/.test(value)) throw new Error('Unix milliseconds must be a whole number.');
    return epochDate(BigInt(value));
  }
  if (mode === 'unix-s') {
    if (!/^[+-]?\d+(?:\.\d{1,3})?$/.test(value)) throw new Error('Unix seconds must be a number with at most three decimal places.');
    const negative = value.startsWith('-'), [whole, fraction = ''] = value.replace(/^[+-]/, '').split('.');
    const milliseconds = BigInt(whole) * 1000n + BigInt(fraction.padEnd(3, '0'));
    return epochDate(negative ? -milliseconds : milliseconds);
  }
  if (!['iso', 'utc', 'local'].includes(mode)) throw new Error('Choose a timestamp input format.');
  const { parts, date, zone } = calendarParts(value, mode === 'iso');
  if (mode === 'utc') return date;
  if (mode === 'iso') {
    if (zone.toUpperCase() === 'Z') return date;
    const hour = Number(zone.slice(1, 3)), minute = Number(zone.slice(4, 6));
    if (hour > 23 || minute > 59) throw new Error('Invalid UTC offset.');
    return new Date(date.getTime() - (zone[0] === '+' ? 1 : -1) * (hour * 60 + minute) * 60000);
  }
  const local = new Date(0); local.setFullYear(parts[0], parts[1] - 1, parts[2]); local.setHours(...parts.slice(3));
  if (!localMatches(local, parts)) throw new Error('This local time does not exist due to a time-zone clock change. Use ISO 8601 with an explicit offset.');
  // Nearby offsets detect repeated wall times, including non-hour DST changes.
  const offsets = new Set();
  for (let hours = -48; hours <= 48; hours += 3) offsets.add(new Date(local.getTime() + hours * 3600000).getTimezoneOffset());
  for (const offset of offsets) {
    const alternate = new Date(local.getTime() + (offset - local.getTimezoneOffset()) * 60000);
    if (alternate.getTime() !== local.getTime() && localMatches(alternate, parts)) throw new Error('This local time occurs twice during a time-zone clock change. Use ISO 8601 with an explicit offset.');
  }
  return local;
}
export function convertTimestamp(value, mode) {
  const date = parseTimestamp(value, mode), ms = date.getTime(), absolute = BigInt(Math.abs(ms));
  const fraction = String(absolute % 1000n).padStart(3, '0').replace(/0+$/, '');
  const seconds = (ms < 0 ? '-' : '') + String(absolute / 1000n) + (fraction ? '.' + fraction : '');
  const pad = (part, size = 2) => String(part).padStart(size, '0');
  const offset = -date.getTimezoneOffset();
  const local = `${pad(date.getFullYear(), 4)}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}.${pad(date.getMilliseconds(), 3)} ${offset >= 0 ? '+' : '-'}${pad(Math.floor(Math.abs(offset) / 60))}:${pad(Math.abs(offset) % 60)}`;
  return { 'Unix seconds': seconds, 'Unix milliseconds': String(ms), UTC: date.toISOString(), Local: local, 'Local time zone': Intl.DateTimeFormat().resolvedOptions().timeZone || 'Browser local time' };
}

const HIDDEN_CHARACTERS = new Map([
  [' ', 'SPACE'], ['\t', 'TAB'], ['\r', 'CR'], ['\n', 'LF'], ['\u00a0', 'NBSP'], ['\u00ad', 'SOFT HYPHEN'],
  ['\u200b', 'ZERO WIDTH SPACE'], ['\u200c', 'ZERO WIDTH NON-JOINER'], ['\u200d', 'ZERO WIDTH JOINER'],
  ['\u200e', 'LEFT-TO-RIGHT MARK'], ['\u200f', 'RIGHT-TO-LEFT MARK'], ['\u202a', 'LEFT-TO-RIGHT EMBEDDING'],
  ['\u202b', 'RIGHT-TO-LEFT EMBEDDING'], ['\u202c', 'POP DIRECTIONAL FORMATTING'], ['\u202d', 'LEFT-TO-RIGHT OVERRIDE'],
  ['\u202e', 'RIGHT-TO-LEFT OVERRIDE'], ['\u202f', 'NARROW NBSP'], ['\u2060', 'WORD JOINER'],
  ['\u2066', 'LEFT-TO-RIGHT ISOLATE'], ['\u2067', 'RIGHT-TO-LEFT ISOLATE'], ['\u2068', 'FIRST STRONG ISOLATE'],
  ['\u2069', 'POP DIRECTIONAL ISOLATE'], ['\ufeff', 'BOM / ZERO WIDTH NBSP']
]);
export function cleanupText(value, operation) {
  if (new TextEncoder().encode(value).length > 1024 * 1024) throw new Error('Clean up text up to 1 MiB.');
  if (operation === 'reveal') return Array.from(value, char => {
    const name = HIDDEN_CHARACTERS.get(char);
    if (name) return `[${name}]${char === '\n' ? '\n' : ''}`;
    return /[\p{Cc}\p{Cf}\p{Z}]/u.test(char) ? `[U+${char.codePointAt(0).toString(16).toUpperCase().padStart(4, '0')}]` : char;
  }).join('');
  const text = value.replace(/\r\n?/g, '\n'), trailingNewline = text.endsWith('\n');
  if (operation === 'upper') return text.toUpperCase();
  if (operation === 'lower') return text.toLowerCase();
  if (operation === 'lf') return text;
  let lines = text === '' ? [] : (trailingNewline ? text.slice(0, -1) : text).split('\n');
  switch (operation) {
    case 'sort-asc': case 'sort-desc': {
      const collator = new Intl.Collator('en', { numeric: true, sensitivity: 'base' });
      lines.sort((a, b) => collator.compare(a, b) * (operation === 'sort-desc' ? -1 : 1)); break;
    }
    case 'unique': case 'unique-insensitive': {
      const seen = new Set();
      lines = lines.filter(line => { const key = operation === 'unique' ? line : line.toLowerCase(); if (seen.has(key)) return false; seen.add(key); return true; }); break;
    }
    case 'trim-lines': lines = lines.map(line => line.trim()); break;
    case 'trim-trailing': lines = lines.map(line => line.replace(/[\t ]+$/, '')); break;
    case 'remove-blank': lines = lines.filter(line => line.trim() !== ''); break;
    case 'collapse': lines = lines.map(line => line.replace(/[\t ]+/g, ' ')); break;
    default: throw new Error('Choose a text cleanup operation.');
  }
  return lines.join('\n') + (trailingNewline && lines.length ? '\n' : '');
}
