import { test } from 'node:test';
import assert from 'node:assert/strict';
import { TransferRate, rateLabel, etaLabel } from '../transfer/rate.mjs';

test('payload rate and remaining time use measured progress, with unknown startup speed', () => {
  const rate = new TransferRate(4096);
  rate.add(0, 0); assert.equal(rate.read(0).bytesPerSecond, null);
  rate.add(1024, 1000);
  assert.deepEqual(rate.read(1000), { bytesPerSecond: 1024, etaSeconds: 3 });
  assert.equal(rateLabel(1024), '1.0 KiB/s'); assert.equal(etaLabel(3), 'About 3s left');
});
test('a stalled transfer decays to zero rather than displaying a stale speed or ETA', () => {
  const rate = new TransferRate(6000);
  rate.add(0, 0); rate.add(3000, 3000);
  assert.equal(rate.read(3000).bytesPerSecond, 1000);
  assert.equal(rate.read(4500).bytesPerSecond, 500);
  assert.deepEqual(rate.read(6001), { bytesPerSecond: 0, etaSeconds: null });
});
test('each file gets independent samples and empty/tiny transfers never show infinite rates', () => {
  const empty = new TransferRate(0); empty.add(0, 0);
  assert.equal(empty.read(0).bytesPerSecond, null);
  const next = new TransferRate(1); next.add(0, 10000); next.add(1, 10000);
  assert.equal(next.read(10000).bytesPerSecond, null);
  assert.equal(rateLabel(null), 'Calculating…'); assert.equal(etaLabel(Infinity), 'Time remaining: —');
});
test('sample history is bounded and invalid counters or reversed clocks are rejected', () => {
  const rate = new TransferRate(2000);
  for (let i = 0; i < 1000; i++) rate.add(i, i * 10);
  assert.ok(rate.samples.length <= 64);
  assert.ok(Number.isFinite(rate.read(10000).bytesPerSecond));
  assert.throws(() => rate.add(500, 10001), /Invalid/);
  assert.throws(() => rate.add(1000, 1), /Invalid/);
  assert.throws(() => rate.add(2001, 10001), /Invalid/);
});
