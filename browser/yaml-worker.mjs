import { formatYAML } from './yaml-engine.mjs';
self.onmessage = event => {
  try { self.postMessage({ ok: true, result: formatYAML(event.data) }); }
  catch (error) { self.postMessage({ ok: false, error: error.message || 'Unable to format this YAML.' }); }
};
