import { MAX_DIFF_INPUT_BYTES, DIFF_DEADLINE_MS, DIFF_TIMEOUT_MESSAGE } from './diff-limits.mjs';

// One disposable worker per comparison: cancel, input edits and timeouts reclaim its state.
export class DiffRunner {
  constructor({ WorkerClass = globalThis.Worker, timeoutMs = DIFF_DEADLINE_MS } = {}) {
    this.WorkerClass = WorkerClass; this.timeoutMs = timeoutMs; this.pending = null;
  }
  cancel() { this.pending?.finish(new DOMException('Comparison canceled.', 'AbortError')); }
  run(before, after) {
    this.cancel();
    if (before.length > MAX_DIFF_INPUT_BYTES || after.length > MAX_DIFF_INPUT_BYTES) return Promise.reject(new Error('Compare text up to 2 MiB per side.'));
    if (!this.WorkerClass) return Promise.reject(new Error('Background comparison is unavailable. Use a browser with Web Worker support.'));
    return new Promise((resolve, reject) => {
      let worker, timer;
      const task = { finish: (error, result) => {
        if (this.pending !== task) return;
        this.pending = null; clearTimeout(timer); worker?.terminate();
        if (error) reject(error); else resolve(result);
      } };
      this.pending = task;
      try {
        worker = new this.WorkerClass(new URL('./diff-worker.mjs', import.meta.url), { type: 'module' });
        timer = setTimeout(() => task.finish(new Error(DIFF_TIMEOUT_MESSAGE)), this.timeoutMs);
        worker.onmessage = event => event.data.ok ? task.finish(null, event.data.result) : task.finish(new Error(event.data.error));
        worker.onerror = event => { event.preventDefault?.(); task.finish(new Error('Background comparison could not run. Reload the page or try a current browser.')); };
        worker.onmessageerror = () => task.finish(new Error('Unable to read the comparison result. Try smaller sections.'));
        worker.postMessage({ before, after });
      } catch (error) { task.finish(error); }
    });
  }
}
