import { validateFiles, FILE_DIFF_TIMEOUT_MS, FILE_DIFF_TIMEOUT_MESSAGE } from './file-diff-engine.mjs';
export class FileDiffRunner {
  constructor({ WorkerClass = globalThis.Worker, timeoutMs = FILE_DIFF_TIMEOUT_MS } = {}) {
    this.WorkerClass = WorkerClass; this.timeoutMs = timeoutMs; this.worker = null; this.requests = new Map(); this.sequence = 0;
  }
  cancel(error = new DOMException('Comparison canceled.', 'AbortError')) {
    this.worker?.terminate(); this.worker = null; clearTimeout(this.timer);
    this.pending?.reject(error); this.pending = null;
    for (const request of this.requests.values()) { clearTimeout(request.timer); request.reject(error); }
    this.requests.clear();
  }
  run(before, after, progress = () => {}) {
    this.cancel();
    try { validateFiles(before, after); if (!this.WorkerClass) throw new Error('Background comparison is unavailable. Use a browser with Web Worker support.'); }
    catch (error) { return Promise.reject(error); }
    return new Promise((resolve, reject) => {
      this.pending = { resolve, reject };
      try {
        const worker = this.worker = new this.WorkerClass(new URL('./file-diff-worker.mjs', import.meta.url), { type: 'module' });
        this.timer = setTimeout(() => { if (worker === this.worker) this.cancel(new Error(FILE_DIFF_TIMEOUT_MESSAGE)); }, this.timeoutMs);
        worker.onmessage = ({ data }) => {
          if (worker !== this.worker) return;
          if (data.type === 'progress') progress(data.progress);
          else if (data.type === 'ready') { clearTimeout(this.timer); const pending = this.pending; this.pending = null; pending?.resolve(data.summary); }
          else if (data.type === 'error') this.cancel(new Error(data.error));
          else {
            const request = this.requests.get(data.id);
            if (request) { clearTimeout(request.timer); this.requests.delete(data.id); request.resolve(data.type === 'export' ? data.blob : data.rows); }
          }
        };
        worker.onerror = event => { event.preventDefault?.(); if (worker === this.worker) this.cancel(new Error('File comparison could not run. Try smaller files or a current desktop browser.')); };
        worker.onmessageerror = () => { if (worker === this.worker) this.cancel(new Error('Unable to read the comparison result.')); };
        worker.postMessage({ type: 'compare', before, after });
      } catch (error) { this.cancel(error); }
    });
  }
  request(type, extra = {}) {
    if (!this.worker || this.pending) return Promise.reject(new Error('Compare the files first.'));
    return new Promise((resolve, reject) => {
      const id = ++this.sequence;
      const timer = setTimeout(() => this.cancel(new Error('Result operation timed out. Compare the files again.')), type === 'export' ? 30000 : 35000);
      this.requests.set(id, { resolve, reject, timer });
      try { this.worker.postMessage({ type, id, ...extra }); } catch (error) { this.cancel(error); }
    });
  }
  range(start, count) { return this.request('range', { start, count }); }
  exportBlob() { return this.request('export'); }
}
