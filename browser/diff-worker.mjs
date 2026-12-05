import { compareText } from './diff-engine.mjs';
self.onmessage = event => {
  try { self.postMessage({ ok: true, result: compareText(event.data.before, event.data.after) }); }
  catch (error) { self.postMessage({ ok: false, error: error.message || 'Unable to compare this text.' }); }
};
