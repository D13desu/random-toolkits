import { diffArrays } from './vendor/diff.mjs';
export const MAX_FILE_BYTES = 50 * 1024 * 1024;
export const MAX_FILE_LINES = 1000000;
export const FILE_DIFF_TIMEOUT_MS = 60000;
export const FILE_DIFF_COMPUTE_MS = 55000;
export const FILE_DIFF_TIMEOUT_MESSAGE = 'File comparison exceeded its processing-time limit. Compare smaller sections.';
export const FILE_CHUNK_BYTES = 1024 * 1024;
export const PREVIEW_CHARACTERS = 4000;

export function validateFiles(before, after) {
  for (const file of [before, after]) {
    if (!file || typeof file.slice !== 'function' || typeof file.size !== 'number') throw new Error('Choose a before and an after text file.');
    if (file.size > MAX_FILE_BYTES) throw new Error('Choose files up to 50 MiB each.');
  }
}
export async function readFileLines(file, { chunkBytes = FILE_CHUNK_BYTES, maxLines = MAX_FILE_LINES, progress = () => {}, checkTime = () => {} } = {}) {
  if (file.size > MAX_FILE_BYTES) throw new Error('Choose files up to 50 MiB each.');
  if (!Number.isInteger(chunkBytes) || chunkBytes < 1) throw new Error('Invalid read chunk size.');
  const decoder = new TextDecoder('utf-8', { fatal: true }), lines = [];
  let pieces = [];
  const push = line => {
    if (lines.length >= maxLines) throw new Error('A file exceeds 1,000,000 lines. Compare smaller sections to stay within browser memory limits.');
    lines.push(line);
  };
  const consume = text => {
    if (text.includes('\0')) throw new Error('A file appears to be binary. Choose UTF-8 text files.');
    let start = 0, end;
    while ((end = text.indexOf('\n', start)) !== -1) {
      let line = text.slice(start, end);
      if (pieces.length) { pieces.push(line); line = pieces.join(''); pieces = []; }
      if (line.endsWith('\r')) line = line.slice(0, -1);
      push(line); start = end + 1;
      if ((lines.length & 8191) === 0) checkTime();
    }
    if (start < text.length) pieces.push(text.slice(start));
  };
  try {
    for (let offset = 0; offset < file.size; offset += chunkBytes) {
      checkTime();
      const end = Math.min(file.size, offset + chunkBytes);
      const bytes = await file.slice(offset, end).arrayBuffer();
      consume(decoder.decode(bytes, { stream: true })); progress(end, file.size);
    }
    consume(decoder.decode());
  } catch (error) {
    if (error instanceof TypeError) throw new Error('Unsupported or invalid text encoding. Choose UTF-8 text files (a UTF-8 BOM is accepted).');
    throw error;
  }
  if (pieces.length || lines.length) push(pieces.join(''));
  checkTime(); progress(file.size, file.size);
  return lines;
}

// Compact segments retain line references in the worker; no full output string is built.
export class FileDiffResult {
  constructor(changes) {
    this.segments = []; this.rows = 0; this.added = 0; this.removed = 0;
    let oldLine = 1, newLine = 1;
    for (const change of changes) {
      this.segments.push({ start: this.rows, oldLine, newLine, kind: change.added ? 'added' : change.removed ? 'removed' : 'equal', values: change.value });
      this.rows += change.value.length;
      if (change.added) this.added += change.value.length;
      else oldLine += change.value.length;
      if (change.removed) this.removed += change.value.length;
      else newLine += change.value.length;
    }
  }
  summary() { return { rows: this.rows, added: this.added, removed: this.removed, firstChangeRow: this.segments.find(segment => segment.kind !== 'equal')?.start ?? null }; }
  range(start, count) {
    if (!Number.isInteger(start) || start < 0 || !Number.isInteger(count) || count < 0 || count > 100) throw new Error('Invalid result range.');
    const output = [], end = Math.min(this.rows, start + count);
    let low = 0, high = this.segments.length;
    while (low < high) { const mid = (low + high) >>> 1; if (this.segments[mid].start <= start) low = mid + 1; else high = mid; }
    for (let segmentIndex = Math.max(0, low - 1); segmentIndex < this.segments.length; segmentIndex++) {
      const segment = this.segments[segmentIndex];
      if (segment.start >= end) break;
      const begin = Math.max(0, start - segment.start), stop = Math.min(segment.values.length, end - segment.start);
      for (let index = begin; index < stop; index++) {
        const line = segment.values[index];
        let length = Math.min(line.length, PREVIEW_CHARACTERS);
        if (length < line.length && /[\uD800-\uDBFF]/.test(line[length - 1])) length--;
        output.push({ row: segment.start + index, oldLine: segment.kind === 'added' ? null : segment.oldLine + index, newLine: segment.kind === 'removed' ? null : segment.newLine + index, kind: segment.kind, text: line.slice(0, length), truncated: length < line.length });
      }
    }
    return output;
  }
  exportBlob(checkTime = () => {}) {
    const chunks = []; let parts = [], size = 0, row = 0;
    for (const segment of this.segments) {
      const prefix = segment.kind === 'added' ? '+ ' : segment.kind === 'removed' ? '- ' : '  ';
      for (const line of segment.values) {
        const part = (row ? '\n' : '') + prefix + line; parts.push(part); size += part.length;
        if ((row++ & 8191) === 0) checkTime();
        if (size >= FILE_CHUNK_BYTES) { chunks.push(new Blob(parts)); parts = []; size = 0; }
      }
    }
    if (parts.length) chunks.push(new Blob(parts));
    checkTime();
    return new Blob(chunks, { type: 'text/plain;charset=utf-8' });
  }
}
export async function compareFiles(before, after, { timeoutMs = FILE_DIFF_COMPUTE_MS, progress = () => {} } = {}) {
  validateFiles(before, after);
  const deadline = performance.now() + timeoutMs;
  const checkTime = () => { if (performance.now() >= deadline) throw new Error(FILE_DIFF_TIMEOUT_MESSAGE); };
  const total = before.size + after.size;
  const a = await readFileLines(before, { checkTime, progress: bytes => progress({ stage: 'Reading before file', loaded: bytes, total }) });
  const b = await readFileLines(after, { checkTime, progress: bytes => progress({ stage: 'Reading after file', loaded: before.size + bytes, total }) });
  progress({ stage: 'Comparing lines', loaded: null, total }); checkTime();
  const changes = diffArrays(a, b, { timeout: deadline - performance.now() });
  if (!changes) throw new Error(FILE_DIFF_TIMEOUT_MESSAGE);
  checkTime(); const result = new FileDiffResult(changes); checkTime(); return result;
}
