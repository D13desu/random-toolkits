// Bounded-memory UTF-8 page editing. Untouched source bytes are never re-encoded.
export const MAX_LARGE_FILE_BYTES = 1024 ** 3;
export const LARGE_PAGE_BYTES = 256 * 1024;
export const MAX_EDITED_PAGE_BYTES = 1024 * 1024;
export const MAX_PATCH_BYTES = 32 * 1024 * 1024;
export const SAVE_CHUNK_BYTES = 1024 * 1024;
const INVALID_POSITION = 0xffffffff;
const sameBytes = (a, b) => a.length === b.length && a.every((byte, i) => byte === b[i]);
function samePatch(a, b) { return !a && !b || Boolean(a && b && a.start === b.start && a.end === b.end && sameBytes(a.bytes, b.bytes)); }
function abort(signal) { if (signal?.aborted) throw new DOMException('Save canceled. The source file is untouched.', 'AbortError'); }
function decode(bytes) {
  let text;
  try { text = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(bytes); }
  catch { throw new Error('This page is not valid UTF-8. Large-file editing supports UTF-8 only.'); }
  if (text.includes('\0')) throw new Error('This page appears to be binary. Choose a UTF-8 text file.');
  return text;
}
export class LargePage {
  constructor({ index, start, end, original, bytes = original, eol }) {
    this.index = index; this.start = start; this.end = end; this.original = original; this.bytes = bytes;
    const bom = start === 0 && bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf ? 3 : 0;
    const raw = decode(bytes.subarray(bom));
    this.eol = eol || /\r\n|\r|\n/.exec(raw)?.[0] || '\n';
    this.text = raw.replace(/\r\n?|\n/g, '\n');
    this.map = new Uint32Array(this.text.length + 1);
    let position = 0, byte = bom;
    this.map[0] = byte;
    for (let i = 0; i < raw.length;) {
      const point = raw.codePointAt(i);
      if (point === 13 && raw[i + 1] === '\n') { i += 2; byte += 2; position++; }
      else {
        const width = point > 0xffff ? 2 : 1;
        if (width === 2) this.map[++position] = INVALID_POSITION;
        i += width; position++; byte += point < 0x80 ? 1 : point < 0x800 ? 2 : point < 0x10000 ? 3 : 4;
      }
      this.map[position] = byte;
    }
  }
  changed(changes) {
    const parts = []; let cursor = 0, size = 0, lastTo = 0;
    for (const { from, to, text } of changes) {
      if (!Number.isInteger(from) || !Number.isInteger(to) || from < lastTo || to < from || to > this.text.length || this.map[from] === INVALID_POSITION || this.map[to] === INVALID_POSITION) throw new Error('An edit would split a Unicode character. Select the whole character.');
      if (typeof text !== 'string' || /[\uD800-\uDFFF]/u.test(text)) throw new Error('Insert valid Unicode text.');
      const inserted = new TextEncoder().encode(text.replace(/\r\n?|\n/g, this.eol));
      const prefix = this.bytes.subarray(cursor, this.map[from]); parts.push(prefix, inserted); size += prefix.length + inserted.length;
      cursor = this.map[to]; lastTo = to;
    }
    const suffix = this.bytes.subarray(cursor); parts.push(suffix); size += suffix.length;
    if (size > MAX_EDITED_PAGE_BYTES) throw new Error('The edited page exceeds 1 MiB. Keep large insertions in a separate file.');
    const bytes = new Uint8Array(size); let offset = 0;
    for (const part of parts) { bytes.set(part, offset); offset += part.length; }
    return new LargePage({ ...this, bytes });
  }
}
export class LargeFileSession {
  constructor(file) {
    if (!file || typeof file.slice !== 'function' || file.size > MAX_LARGE_FILE_BYTES) throw new Error('Choose a text file up to 1 GiB.');
    this.file = file; this.pages = Math.max(1, Math.ceil(file.size / LARGE_PAGE_BYTES));
    this.patches = new Map(); this.savedPatches = new Map(); this.dirtyPages = new Set(); this.patchBytes = 0;
  }
  get dirty() { return this.dirtyPages.size > 0; }
  get outputSize() { return this.file.size + [...this.patches.values()].reduce((sum, patch) => sum + patch.bytes.length - (patch.end - patch.start), 0); }
  async boundary(nominal) {
    if (nominal <= 0) return 0;
    if (nominal >= this.file.size) return this.file.size;
    const from = nominal - 1, bytes = new Uint8Array(await this.file.slice(from, Math.min(this.file.size, nominal + 5)).arrayBuffer());
    let index = 1;
    while (index < bytes.length && (bytes[index] & 0xc0) === 0x80) index++;
    if (index >= bytes.length && from + index < this.file.size) throw new Error('Invalid UTF-8 at a page boundary.');
    if (bytes[index] === 10 && bytes[index - 1] === 13) index++;
    return from + index;
  }
  async page(index) {
    if (!Number.isInteger(index) || index < 0 || index >= this.pages) throw new Error('Choose a source page within the file.');
    const [start, end] = await Promise.all([this.boundary(index * LARGE_PAGE_BYTES), this.boundary((index + 1) * LARGE_PAGE_BYTES)]);
    const original = new Uint8Array(await this.file.slice(start, end).arrayBuffer()), patch = this.patches.get(index);
    if (!patch) return new LargePage({ index, start, end, original });
    const bytes = new Uint8Array(original.length - (patch.end - patch.start) + patch.bytes.length);
    bytes.set(original.subarray(0, patch.start - start)); bytes.set(patch.bytes, patch.start - start);
    bytes.set(original.subarray(patch.end - start), patch.start - start + patch.bytes.length);
    return new LargePage({ index, start, end, original, bytes, eol: patch.eol });
  }
  edit(page, changes, { commit = true } = {}) { return this.stagePage(page.changed(changes), commit); }
  replacePageBytes(page, bytes) { return this.stagePage(new LargePage({ ...page, bytes })); }
  stagePage(next, commit = true) {
    if (next.bytes.length > MAX_EDITED_PAGE_BYTES) throw new Error('The edited page exceeds 1 MiB.');
    const a = next.original, b = next.bytes;
    let prefix = 0, suffix = 0;
    while (prefix < Math.min(a.length, b.length) && a[prefix] === b[prefix]) prefix++;
    while (suffix < Math.min(a.length, b.length) - prefix && a[a.length - suffix - 1] === b[b.length - suffix - 1]) suffix++;
    const patch = prefix === a.length && prefix === b.length ? null : { page: next.index, eol: next.eol, start: next.start + prefix, end: next.end - suffix, bytes: b.slice(prefix, b.length - suffix) };
    const old = this.patches.get(next.index);
    const budget = this.patchBytes - (old?.bytes.length || 0) + (patch?.bytes.length || 0);
    if (budget > MAX_PATCH_BYTES) throw new Error('Staged edits exceed the 32 MiB memory budget. Save a copy and reopen it to continue.');
    const output = this.outputSize - (old ? old.bytes.length - (old.end - old.start) : 0) + (patch ? patch.bytes.length - (patch.end - patch.start) : 0);
    if (output > MAX_LARGE_FILE_BYTES) throw new Error('The edited file would exceed 1 GiB.');
    if (commit) {
      if (patch) this.patches.set(next.index, patch); else this.patches.delete(next.index);
      this.patchBytes = budget;
      if (samePatch(patch, this.savedPatches.get(next.index))) this.dirtyPages.delete(next.index); else this.dirtyPages.add(next.index);
    }
    return next;
  }
  async saveTo(writable, { signal, progress = () => {}, committing = () => {} } = {}) {
    const snapshot = new Map(this.patches), patches = [...snapshot.values()].sort((a, b) => a.start - b.start || a.page - b.page);
    const total = this.file.size + patches.reduce((sum, patch) => sum + patch.bytes.length - (patch.end - patch.start), 0);
    const decoder = new TextDecoder('utf-8', { fatal: true });
    let written = 0, chunks = 0;
    const onAbort = () => { Promise.resolve(writable.abort()).catch(() => {}); };
    signal?.addEventListener('abort', onAbort, { once: true });
    const validate = (bytes, final = false) => {
      let text;
      try { text = final ? decoder.decode() : decoder.decode(bytes, { stream: true }); }
      catch { throw new Error('Save stopped: the file contains invalid UTF-8. The source file is untouched.'); }
      if (text.includes('\0')) throw new Error('Save stopped: the file contains binary data. The source file is untouched.');
    };
    const write = async bytes => {
      abort(signal); validate(bytes); await writable.write(bytes); written += bytes.length; progress(written, total); abort(signal);
      if (++chunks % 8 === 0) await new Promise(resolve => setTimeout(resolve, 0));
    };
    const copy = async (start, end) => {
      for (let offset = start; offset < end; offset += SAVE_CHUNK_BYTES) {
        abort(signal); await write(new Uint8Array(await this.file.slice(offset, Math.min(end, offset + SAVE_CHUNK_BYTES)).arrayBuffer()));
      }
    };
    try {
      abort(signal); let cursor = 0;
      for (const patch of patches) { await copy(cursor, patch.start); if (patch.bytes.length) await write(patch.bytes); cursor = patch.end; }
      await copy(cursor, this.file.size); validate(null, true); abort(signal); committing(); await writable.close();
      this.savedPatches = snapshot; this.dirtyPages.clear();
      for (const index of new Set([...this.patches.keys(), ...snapshot.keys()])) if (!samePatch(this.patches.get(index), snapshot.get(index))) this.dirtyPages.add(index);
      progress(written, total); return written;
    } catch (error) { try { await writable.abort(); } catch {} if (signal?.aborted) throw new DOMException('Save canceled. The source file is untouched.', 'AbortError'); throw error; }
    finally { signal?.removeEventListener('abort', onAbort); }
  }
}
