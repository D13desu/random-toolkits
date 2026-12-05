import { diffArrays } from './vendor/diff.mjs';
import { MAX_DIFF_INPUT_BYTES, MAX_DIFF_OUTPUT_BYTES, DIFF_COMPUTE_MS, DIFF_TIMEOUT_MESSAGE } from './diff-limits.mjs';

// Runs in the worker in production. Exported separately for deterministic tests.
export function compareText(before, after, { timeoutMs = DIFF_COMPUTE_MS } = {}) {
  const encoder = new TextEncoder(), deadline = performance.now() + timeoutMs;
  for (const input of [before, after]) {
    if (input.length > MAX_DIFF_INPUT_BYTES || encoder.encode(input).length > MAX_DIFF_INPUT_BYTES) throw new Error('Compare text up to 2 MiB per side.');
  }
  const lines = text => text === '' ? [] : text.replace(/\r\n/g, '\n').split('\n');
  const a = lines(before), b = lines(after);
  const remaining = deadline - performance.now();
  if (remaining <= 0) throw new Error(DIFF_TIMEOUT_MESSAGE);
  // Myers O((N+M)D), with common-prefix/suffix handling in jsdiff. No N×M table.
  const changes = diffArrays(a, b, { timeout: remaining });
  if (!changes) throw new Error(DIFF_TIMEOUT_MESSAGE);
  const output = [];
  let added = 0, removed = 0, characters = 0, count = 0;
  for (const change of changes) {
    const prefix = change.added ? '+ ' : change.removed ? '- ' : '  ';
    if (change.added) added += change.count;
    if (change.removed) removed += change.count;
    for (const line of change.value) {
      characters += prefix.length + line.length + (count ? 1 : 0);
      if (characters > MAX_DIFF_OUTPUT_BYTES) throw new Error('Comparison result exceeds 8 MiB. Compare smaller sections.');
      if ((count++ & 1023) === 0 && performance.now() >= deadline) throw new Error(DIFF_TIMEOUT_MESSAGE);
      output.push(prefix + line);
    }
  }
  const text = output.join('\n');
  if (encoder.encode(text).length > MAX_DIFF_OUTPUT_BYTES) throw new Error('Comparison result exceeds 8 MiB. Compare smaller sections.');
  if (performance.now() >= deadline) throw new Error(DIFF_TIMEOUT_MESSAGE);
  return { text, added, removed };
}
