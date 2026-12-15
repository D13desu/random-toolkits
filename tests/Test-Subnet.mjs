import { test } from 'node:test';
import assert from 'node:assert/strict';
import { calculateCIDR, planSubnet, formatSubnet } from '../browser/subnet.mjs';

test('50 VMs and one gateway require /26, with optional address ranges', () => {
  const r = planSubnet({ devices: '50', gateways: '1', extra: '0', ip: '192.168.1.20' });
  assert.equal(r.required, 51); assert.equal(r.prefix, 26);
  assert.equal(r.mask, '255.255.255.192'); assert.equal(r.total, 64);
  assert.equal(r.usable, 62); assert.equal(r.spare, 11);
  assert.equal(r.cidr, '192.168.1.0/26'); assert.equal(r.first, '192.168.1.1'); assert.equal(r.last, '192.168.1.62');
  assert.equal(r.broadcast, '192.168.1.63'); assert.deepEqual(r.smaller, { prefix: 27, usable: 30 });
  const text = formatSubnet(r);
  assert.match(text, /A \/27 has 30 usable addresses and cannot fit 51/);
  assert.match(text, /Network and broadcast addresses are reserved/);
});
test('sizing chooses the smallest standard LAN at every power-of-two boundary', () => {
  for (let prefix = 0; prefix <= 30; prefix++) {
    const usable = 2 ** (32 - prefix) - 2;
    const r = planSubnet({ devices: usable, gateways: 0 });
    assert.equal(r.prefix, prefix); assert.equal(r.spare, 0);
    if (prefix > 0) {
      const larger = planSubnet({ devices: usable + 1, gateways: 0 });
      assert.equal(larger.prefix, prefix - 1); assert.ok(larger.usable >= usable + 1);
    }
  }
  assert.equal(planSubnet({ devices: 1, gateways: 0 }).prefix, 30);
  assert.equal(planSubnet({ devices: 61, gateways: 1, extra: 1 }).prefix, 25);
});
test('sizing without an IP does not invent an allocation or address range', () => {
  const r = planSubnet({ devices: 51, gateways: 0 });
  assert.equal(r.prefix, 26); assert.equal(r.network, null); assert.equal(r.cidr, null);
  assert.doesNotMatch(formatSubnet(r), /Subnet containing IP|Usable address range/);
  assert.match(formatSubnet(r), /Smallest subnet\s+\/26/);
});
test('forward CIDR normalizes host addresses and handles high IPv4 values', () => {
  const r = calculateCIDR('192.168.1.130/26');
  assert.equal(r.cidr, '192.168.1.128/26'); assert.equal(r.mask, '255.255.255.192');
  assert.equal(r.wildcard, '0.0.0.63'); assert.equal(r.first, '192.168.1.129'); assert.equal(r.broadcast, '192.168.1.191');
  assert.equal(calculateCIDR('255.255.255.255/24').network, '255.255.255.0');
  assert.equal(calculateCIDR('128.0.0.1/1').broadcast, '255.255.255.255');
});
test('/0, /31 and /32 have explicit address semantics', () => {
  const full = calculateCIDR('255.255.255.255/0');
  assert.equal(full.network, '0.0.0.0'); assert.equal(full.mask, '0.0.0.0');
  assert.equal(full.total, 4294967296); assert.equal(full.usable, 4294967294);
  const link = calculateCIDR('192.0.2.1/31');
  assert.equal(link.first, '192.0.2.0'); assert.equal(link.last, '192.0.2.1'); assert.equal(link.usable, 2); assert.equal(link.broadcast, null);
  assert.match(formatSubnet(link), /point-to-point link/);
  const host = calculateCIDR('192.0.2.1/32');
  assert.equal(host.first, host.last); assert.equal(host.usable, 1); assert.equal(host.broadcast, null);
  assert.match(formatSubnet(host), /one host address/);
});
test('all prefixes agree with independent BigInt mask arithmetic', () => {
  const address = n => [24n, 16n, 8n, 0n].map(s => String((n >> s) & 255n)).join('.');
  for (const ip of [0n, 1n, 0x7fffffffn, 0x80000000n, 0xc0a801c5n, 0xffffffffn]) {
    for (let prefix = 0; prefix <= 32; prefix++) {
      const r = calculateCIDR(`${address(ip)}/${prefix}`);
      const mask = (0xffffffffn << BigInt(32 - prefix)) & 0xffffffffn;
      assert.equal(r.network, address(ip & mask));
      assert.equal(r.end, address((ip & mask) | (0xffffffffn ^ mask)));
      assert.equal(r.mask, address(mask));
    }
  }
});
test('reject malformed addresses, invalid counts and impossible requirements', () => {
  for (const text of ['', '10.0.0.256/24', '010.0.0.1/24', '10.1/24', '1.2.3.4/-1', '1.2.3.4/33', '1.2.3.4/01', '::1/64', '1.2.3.4/24/24']) assert.throws(() => calculateCIDR(text), text);
  for (const devices of ['', '-1', '1.5', '1e3', 'NaN', 'Infinity', '1,000', '9'.repeat(1000)]) assert.throws(() => planSubnet({ devices, gateways: 0 }), devices);
  assert.throws(() => planSubnet({ devices: 0, gateways: 0 }));
  assert.throws(() => planSubnet({ devices: 4294967294, gateways: 1 }));
  assert.throws(() => planSubnet({ devices: 1, gateways: -1 }));
  assert.throws(() => planSubnet({ devices: 1, extra: 0.1 }));
  assert.throws(() => planSubnet({ devices: 50, ip: '192.168.1.0/24' }));
});
