const ROW_HEIGHT = 22, PAGE_ROWS = 10000;
export class FileDiffView {
  constructor(runner, { error = () => {} } = {}) {
    this.runner = runner; this.error = error; this.revision = 0;
    for (const id of ['file-result', 'file-diff-scroll', 'file-diff-spacer', 'file-diff-rows', 'file-page', 'file-prev', 'file-next', 'file-go', 'file-row']) this[id] = document.getElementById(id);
    this['file-diff-scroll'].addEventListener('scroll', () => this.schedule());
    window.addEventListener('resize', () => this.schedule());
    this['file-prev'].addEventListener('click', () => this.setPage(this.page - 1));
    this['file-next'].addEventListener('click', () => this.setPage(this.page + 1));
    this['file-go'].addEventListener('click', () => this.go());
    this['file-row'].addEventListener('keydown', event => { if (event.key === 'Enter') { event.preventDefault(); this.go(); } });
    this.reset();
  }
  reset() {
    this.revision++; this.summary = null; this.page = 0; this.inFlight = false; this.desired = null;
    this['file-result'].hidden = true; this['file-diff-rows'].replaceChildren(); this['file-row'].value = '';
  }
  show(summary) {
    this.reset(); this.summary = summary; this['file-result'].hidden = false;
    const first = summary.firstChangeRow ?? 0;
    this['file-row'].max = String(Math.max(1, summary.rows)); this['file-row'].value = summary.rows ? String(first + 1) : '';
    this.setPage(Math.floor(first / PAGE_ROWS), first);
  }
  setPage(page, row = null) {
    if (!this.summary) return;
    this.page = Math.max(0, Math.min(Math.ceil(this.summary.rows / PAGE_ROWS) - 1, page));
    this.page = Math.max(0, this.page);
    const begin = this.page * PAGE_ROWS, count = Math.min(PAGE_ROWS, this.summary.rows - begin);
    this['file-diff-spacer'].style.height = Math.max(1, count * ROW_HEIGHT) + 'px';
    this['file-page'].textContent = this.summary.rows ? `Rows ${begin + 1}–${begin + count} of ${this.summary.rows} · Page ${this.page + 1}/${Math.ceil(this.summary.rows / PAGE_ROWS)}` : 'Both inputs are empty.';
    this['file-prev'].disabled = this.page === 0;
    this['file-next'].disabled = begin + count >= this.summary.rows;
    this['file-go'].disabled = !this.summary.rows;
    this['file-diff-scroll'].scrollTop = row === null ? 0 : (row - begin) * ROW_HEIGHT;
    this['file-diff-rows'].replaceChildren(); this.desired = { start: -1, count: 0 }; this.schedule();
  }
  go() {
    const value = Number(this['file-row'].value);
    if (!this.summary || !Number.isInteger(value) || value < 1 || value > this.summary.rows) {
      this['file-row'].setCustomValidity('Enter a row number within the result.'); this['file-row'].reportValidity(); return;
    }
    this['file-row'].setCustomValidity(''); this.setPage(Math.floor((value - 1) / PAGE_ROWS), value - 1);
    this['file-diff-scroll'].focus();
  }
  schedule() {
    if (this.frame) return;
    this.frame = requestAnimationFrame(() => { this.frame = null; this.render(); });
  }
  async render() {
    if (!this.summary) return;
    const startInPage = Math.max(0, Math.floor(this['file-diff-scroll'].scrollTop / ROW_HEIGHT) - 3);
    const start = this.page * PAGE_ROWS + startInPage;
    const count = Math.max(0, Math.min(60, Math.ceil(this['file-diff-scroll'].clientHeight / ROW_HEIGHT) + 10, this.summary.rows - start, PAGE_ROWS - startInPage));
    this.desired = { start, count };
    if (this.inFlight) return;
    this.inFlight = true; const revision = this.revision;
    try {
      const rows = await this.runner.range(start, count);
      if (revision !== this.revision || this.desired.start !== start || this.desired.count !== count) return;
      this['file-diff-rows'].style.transform = `translateY(${startInPage * ROW_HEIGHT}px)`;
      this['file-diff-rows'].replaceChildren(...rows.map(row => {
        const element = document.createElement('div'); element.className = 'file-diff-row'; element.dataset.kind = row.kind; element.dataset.row = String(row.row + 1);
        const text = row.text.replace(/\r/g, '[CR]').replace(/\u2028/g, '[U+2028]').replace(/\u2029/g, '[U+2029]') + (row.truncated ? ' … [preview shortened; download contains the full line]' : '');
        for (const value of [row.oldLine ?? '', row.newLine ?? '', row.kind === 'added' ? '+' : row.kind === 'removed' ? '−' : ' ', text]) {
          const cell = document.createElement('span'); cell.textContent = String(value); element.append(cell);
        }
        if (row.spans) {
          const cell = element.lastElementChild;
          cell.replaceChildren(...row.spans.map(part => {
            const span = document.createElement('span');
            if (part.changed) span.className = 'diff-word-change';
            span.textContent = part.text.replace(/\r/g, '[CR]').replace(/\u2028/g, '[U+2028]').replace(/\u2029/g, '[U+2029]');
            return span;
          }));
        }
        return element;
      }));
    } catch (error) { if (revision === this.revision && error.name !== 'AbortError') { this.reset(); this.error(error); } }
    finally {
      if (revision === this.revision) {
        this.inFlight = false;
        if (this.desired && (this.desired.start !== start || this.desired.count !== count)) this.schedule();
      }
    }
  }
}
