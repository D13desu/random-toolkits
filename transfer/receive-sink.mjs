import { MEMORY_LIMIT, ACK_INTERVAL } from './protocol.mjs?v=6';

export class MemorySink {
  constructor(size) {
    if (size > MEMORY_LIMIT) throw Error('Files larger than 100 MiB need disk-backed receiving: direct-to-disk or supported browser temporary files.');
    this.parts = [];
    this.kind = 'memory';
    this.stopped = false;
  }
  async write(data) {
    if (this.stopped) throw Error('Receiving was cancelled.');
    this.parts.push(data);
  }
  async finish() {
    if (this.stopped) throw Error('Receiving was cancelled.');
    const blob = new Blob(this.parts, { type: 'application/octet-stream' });
    this.parts = [];
    this.stopped = true;
    return { blob, saved: false };
  }
  async abort() { this.stopped = true; this.parts = []; }
}

// The browser stages writes until close(). No private browser-storage spool or
// full-file Blob is created for disk transfers. Selection is an explicit user action.
export class DiskSink {
  constructor(stream) {
    this.stream = stream;
    this.kind = 'disk';
    this.stopped = false;
    this.inFlight = Promise.resolve();
    this.parts = [];
    this.buffered = 0;
  }
  async write(data) {
    if (this.stopped) throw Error('Receiving was cancelled.');
    this.parts.push(data);
    this.buffered += data.byteLength;
    if (this.buffered >= ACK_INTERVAL) await this.flush();
  }
  async flush() {
    if (this.stopped) throw Error('Receiving was cancelled.');
    if (!this.parts.length) return;
    const block = new Blob(this.parts);
    this.parts = [];
    this.buffered = 0;
    this.inFlight = this.stream.write(block);
    await this.inFlight;
  }
  async finish() {
    if (this.stopped) throw Error('Receiving was cancelled.');
    await this.flush();
    if (this.stopped) throw Error('Receiving was cancelled.');
    this.inFlight = this.stream.close();
    await this.inFlight;
    this.stopped = true;
    return { saved: true };
  }
  async abort() {
    if (this.stopped) return;
    this.stopped = true;
    this.parts = [];
    this.buffered = 0;
    // A native write may still be pending. Abort after it settles; never commit
    // buffered writes on cancellation. Closing a tab is handled by the browser.
    await this.inFlight.catch(() => {});
    await this.stream.abort();
  }
}
