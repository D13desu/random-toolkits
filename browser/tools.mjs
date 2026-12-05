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
