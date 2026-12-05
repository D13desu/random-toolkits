import { diffWordsWithSpace } from './vendor/diff.mjs';
const PREVIEW_LENGTH = 4000;
// Keep line indexes in typed arrays; only build highlighted spans for visible rows.
export class TextDiffModel {
  constructor(text) {
    this.lines = text ? text.split('\n') : [];
    const count = this.lines.length;
    this.oldLines = new Int32Array(count); this.newLines = new Int32Array(count); this.pairs = new Int32Array(count).fill(-1);
    this.cache = new Map(); let oldLine = 0, newLine = 0;
    this.firstChangeRow = null;
    for (let i = 0; i < count; i++) {
      const kind = this.lines[i][0];
      if (kind !== '+') this.oldLines[i] = ++oldLine;
      if (kind !== '-') this.newLines[i] = ++newLine;
      if (kind !== ' ' && this.firstChangeRow === null) this.firstChangeRow = i;
      if (kind === '-' && (i === 0 || this.lines[i - 1][0] !== '-')) {
        let end = i; while (end < count && this.lines[end][0] === '-') end++;
        let added = end; while (added < count && this.lines[added][0] === '+') added++;
        for (let j = 0; j < Math.min(end - i, added - end); j++) { this.pairs[i + j] = end + j; this.pairs[end + j] = i + j; }
      }
    }
  }
  highlights(index) {
    const pair = this.pairs[index];
    if (pair < 0) return null;
    const removed = this.lines[index][0] === '-' ? index : pair, added = removed === index ? pair : index;
    if (!this.cache.has(removed)) {
      const a = this.lines[removed].slice(2), b = this.lines[added].slice(2);
      let spans = null;
      // Intraline matching is optional and bounded; whole-line colors always apply.
      if (a.length <= PREVIEW_LENGTH && b.length <= PREVIEW_LENGTH) {
        const parts = diffWordsWithSpace(a, b, { timeout: 4, maxEditLength: 200 });
        if (parts && parts.length <= 200) spans = [parts.filter(p => !p.added).map(p => ({ text: p.value, changed: Boolean(p.removed) })), parts.filter(p => !p.removed).map(p => ({ text: p.value, changed: Boolean(p.added) }))];
      }
      if (this.cache.size >= 120) this.cache.delete(this.cache.keys().next().value);
      this.cache.set(removed, spans);
    }
    return this.cache.get(removed)?.[index === removed ? 0 : 1] ?? null;
  }
  range(start, count) {
    return this.lines.slice(start, start + count).map((line, offset) => {
      const row = start + offset, full = line.slice(2);
      let end = PREVIEW_LENGTH;
      if (/[\uD800-\uDBFF]/.test(full[end - 1] || '') && /[\uDC00-\uDFFF]/.test(full[end] || '')) end--;
      return { row, kind: line[0] === '+' ? 'added' : line[0] === '-' ? 'removed' : 'same', oldLine: this.oldLines[row] || null, newLine: this.newLines[row] || null, text: full.slice(0, end), truncated: full.length > end, spans: full.length <= PREVIEW_LENGTH ? this.highlights(row) : null };
    });
  }
  get summary() { return { rows: this.lines.length, firstChangeRow: this.firstChangeRow }; }
}
