// IPv4 arithmetic only: no address enumeration or network access.
const MAX = 2 ** 32 - 1;
const MAX_HOSTS = MAX - 1;
function ipv4(value) {
  const text = String(value).trim();
  if (!/^(?:0|[1-9]\d{0,2})(?:\.(?:0|[1-9]\d{0,2})){3}$/.test(text)) {
    throw new Error('Enter an IPv4 address such as 192.168.1.10.');
  }
  const octets = text.split('.').map(Number);
  if (octets.some(n => n > 255)) throw new Error('IPv4 octets must be between 0 and 255.');
  return octets.reduce((n, octet) => n * 256 + octet, 0);
}
function address(n) {
  return [24, 16, 8, 0].map(shift => Math.floor(n / 2 ** shift) % 256).join('.');
}
function details(prefix, ip = null) {
  const total = 2 ** (32 - prefix), mask = MAX - total + 1;
  const network = ip === null ? null : Math.floor(ip / total) * total;
  const end = network === null ? null : network + total - 1;
  const normal = prefix <= 30;
  return {
    prefix, mask: address(mask), wildcard: address(total - 1), total,
    usable: normal ? total - 2 : total,
    model: normal ? 'Standard IPv4 LAN' : prefix === 31 ? 'Point-to-point link (RFC 3021)' : 'Single host route',
    cidr: network === null ? null : `${address(network)}/${prefix}`,
    network: network === null ? null : address(network),
    end: end === null ? null : address(end),
    first: network === null ? null : address(network + (normal ? 1 : 0)),
    last: end === null ? null : address(end - (normal ? 1 : 0)),
    broadcast: end === null || !normal ? null : address(end)
  };
}
export function calculateCIDR(value) {
  const text = String(value).trim();
  if (text.length > 18 || !/^[^/]+\/(?:0|[1-9]\d?)$/.test(text)) throw new Error('Enter IPv4/CIDR, for example 192.168.1.10/24.');
  const [ip, rawPrefix] = text.split('/'), prefix = Number(rawPrefix);
  if (prefix > 32) throw new Error('IPv4 prefixes must be between /0 and /32.');
  return details(prefix, ipv4(ip));
}
function count(value, label) {
  const text = String(value).trim();
  if (!/^\d{1,10}$/.test(text)) throw new Error(`${label}: enter a whole number from 0 to ${MAX_HOSTS}.`);
  const n = Number(text);
  if (n > MAX_HOSTS) throw new Error(`${label} exceeds IPv4 capacity.`);
  return n;
}
export function planSubnet({ devices, gateways = 1, extra = 0, ip = '' }) {
  const counts = { devices: count(devices, 'Devices / VMs'), gateways: count(gateways, 'Gateways'), extra: count(extra, 'Extra usable addresses') };
  const required = counts.devices + counts.gateways + counts.extra;
  if (!required) throw new Error('Request at least one usable address.');
  if (required > MAX_HOSTS) throw new Error('The combined requirement exceeds the capacity of an IPv4 subnet.');
  // Standard LAN sizing always reserves network and broadcast; /31 and /32 are special uses.
  let prefix = 30;
  while (2 ** (32 - prefix) - 2 < required) prefix--;
  const result = details(prefix, String(ip).trim() ? ipv4(ip) : null);
  return { ...result, ...counts, required, spare: result.usable - required,
    smaller: prefix === 30 ? null : { prefix: prefix + 1, usable: 2 ** (31 - prefix) - 2 } };
}
export function formatSubnet(result) {
  const lines = [];
  const add = (name, value) => lines.push(`${name.padEnd(24)} ${value}`);
  const number = n => n.toLocaleString('en-US');
  if ('required' in result) {
    add('Devices / VMs', number(result.devices)); add('Gateways', number(result.gateways)); add('Extra usable addresses', number(result.extra));
    add('Required usable addresses', number(result.required)); lines.push('');
    add('Smallest subnet', `/${result.prefix}`);
  } else add('Prefix', `/${result.prefix}`);
  add('Subnet mask', result.mask); add('Wildcard mask', result.wildcard);
  add('Total addresses', number(result.total)); add('Usable addresses', number(result.usable));
  if ('spare' in result) add('Spare usable addresses', number(result.spare));
  add('Addressing model', result.model);
  if (result.cidr) {
    lines.push(''); add('Subnet containing IP', result.cidr); add('Network / block start', result.network);
    add('Full address range', `${result.network} – ${result.end}`); add('Usable address range', `${result.first} – ${result.last}`);
    add('Broadcast', result.broadcast ?? 'Not applicable');
  }
  if ('required' in result) {
    lines.push('', result.smaller ? `A /${result.smaller.prefix} has ${number(result.smaller.usable)} usable addresses and cannot fit ${number(result.required)}.` : 'A /30 is the smallest standard LAN subnet (2 usable addresses). /31 and /32 are special-use prefixes.');
  }
  lines.push('', result.prefix <= 30 ? 'Network and broadcast addresses are reserved. Cloud platforms may reserve additional addresses.' : result.prefix === 31 ? '/31 uses both addresses on a point-to-point link; it has no broadcast address.' : '/32 describes one host address; it has no broadcast address.');
  return lines.join('\n');
}
