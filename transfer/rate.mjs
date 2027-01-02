// Payload progress, not packet throughput. Retain at most one sample before
// the rolling window so idle periods decay naturally to zero.
export class TransferRate {
  constructor(total, windowMs = 3000) { this.total = total; this.windowMs = windowMs; this.samples = []; }
  add(bytes, time = performance.now()) {
    const last = this.samples.at(-1);
    if (!Number.isSafeInteger(bytes) || bytes < 0 || bytes > this.total || (last && (bytes < last.bytes || time < last.time)))
      throw Error('Invalid transfer progress sample.');
    this.samples.push({ bytes, time });
    while (this.samples.length > 64) this.samples.shift();
    this.trim(time);
  }
  trim(time) {
    while (this.samples.length > 1 && this.samples[1].time <= time - this.windowMs) this.samples.shift();
  }
  read(time = performance.now()) {
    if (!this.samples.length) return { bytesPerSecond: null, etaSeconds: null };
    this.trim(time);
    const first = this.samples[0], last = this.samples.at(-1), start = Math.max(first.time, time - this.windowMs);
    if (time - start < 200) return { bytesPerSecond: null, etaSeconds: null };
    const next = this.samples[1];
    const initial = start <= first.time ? first.bytes : next
      ? first.bytes + (next.bytes - first.bytes) * Math.min(1, (start - first.time) / Math.max(1, next.time - first.time)) : last.bytes;
    const bytesPerSecond = Math.max(0, (last.bytes - initial) * 1000 / (time - start));
    return { bytesPerSecond, etaSeconds: bytesPerSecond > 0 ? Math.max(0, this.total - last.bytes) / bytesPerSecond : null };
  }
}
export function rateLabel(rate) {
  if (rate === null || !Number.isFinite(rate)) return 'Calculating…';
  const power = rate > 0 ? Math.min(4, Math.floor(Math.log(rate) / Math.log(1024))) : 0;
  return `${(rate / 1024 ** Math.max(0, power)).toFixed(power > 0 ? 1 : 0)} ${['B', 'KiB', 'MiB', 'GiB', 'TiB'][Math.max(0, power)]}/s`;
}
export function etaLabel(seconds) {
  if (seconds === null || !Number.isFinite(seconds)) return 'Time remaining: —';
  if (seconds < 1) return 'Finishing…';
  if (seconds < 60) return `About ${Math.ceil(seconds)}s left`;
  if (seconds < 3600) return `About ${Math.ceil(seconds / 60)}m left`;
  return `About ${(seconds / 3600).toFixed(1)}h left`;
}
