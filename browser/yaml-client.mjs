// Dispose of each worker after success, failure, cancellation or a 10-second limit.
export class YAMLRunner {
  constructor({ WorkerClass = globalThis.Worker, timeoutMs = 10000 } = {}) { this.pending = null; this.WorkerClass = WorkerClass; this.timeoutMs = timeoutMs; }
  cancel() { this.pending?.finish(new DOMException('YAML formatting canceled.', 'AbortError')); }
  run(input) {
    this.cancel();
    if (input.length > 1024 * 1024) return Promise.reject(new Error('Format YAML up to 1 MiB.'));
    if (!this.WorkerClass) return Promise.reject(new Error('YAML formatting requires Web Worker support.'));
    return new Promise((resolve, reject) => {
      let worker, timer;
      const task = { finish: (error, result) => {
        if (this.pending !== task) return;
        this.pending = null; clearTimeout(timer); worker?.terminate();
        if (error) reject(error); else resolve(result);
      } };
      this.pending = task;
      try {
        worker = new this.WorkerClass(new URL('./yaml-worker.mjs', import.meta.url), { type: 'module' });
        timer = setTimeout(() => task.finish(new Error('YAML formatting exceeded 10 seconds. Try a smaller document.')), this.timeoutMs);
        worker.onmessage = event => event.data.ok ? task.finish(null, event.data.result) : task.finish(new Error(event.data.error));
        worker.onerror = event => { event.preventDefault?.(); task.finish(new Error('YAML formatting could not run. Reload the page or try a current browser.')); };
        worker.onmessageerror = () => task.finish(new Error('Unable to read the YAML result.'));
        worker.postMessage(input);
      } catch (error) { task.finish(error); }
    });
  }
}
