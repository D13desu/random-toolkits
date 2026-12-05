import { compareFiles, FILE_DIFF_TIMEOUT_MESSAGE } from './file-diff-engine.mjs';
let result;
self.onmessage = async ({ data }) => {
  try {
    if (data.type === 'compare') {
      result = await compareFiles(data.before, data.after, { progress: progress => self.postMessage({ type: 'progress', progress }) });
      self.postMessage({ type: 'ready', summary: result.summary() });
    } else if (data.type === 'range' && result) {
      self.postMessage({ type: 'range', id: data.id, rows: result.range(data.start, data.count) });
    } else if (data.type === 'export' && result) {
      const deadline = performance.now() + 25000;
      const blob = result.exportBlob(() => { if (performance.now() >= deadline) throw new Error(FILE_DIFF_TIMEOUT_MESSAGE); });
      self.postMessage({ type: 'export', id: data.id, blob });
    } else throw new Error('No file comparison is available. Compare the files again.');
  } catch (error) { self.postMessage({ type: 'error', id: data.id, error: error.message || 'Unable to compare these files.' }); }
};
