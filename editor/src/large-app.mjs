import { EditorState, Compartment } from '@codemirror/state';
import { EditorView, keymap, lineNumbers, highlightActiveLine, highlightActiveLineGutter, drawSelection } from '@codemirror/view';
import { defaultKeymap, indentWithTab } from '@codemirror/commands';
import { search, searchKeymap, openSearchPanel } from '@codemirror/search';
import { oneDark } from '@codemirror/theme-one-dark';
import { LargeFileSession } from './large-files.mjs';
import { safeName } from './files.mjs';
const $ = id => document.getElementById(id);
const readonly = new Compartment(), wrapping = new Compartment();
const supported = typeof window.showOpenFilePicker === 'function' && typeof window.showSaveFilePicker === 'function';
let session, sourceHandle, page, busy = false, saving = false, controller;
let undoPages = [], redoPages = [];
const remember = (stack, value) => { stack.push(value); if (stack.length > 20) stack.shift(); };
function message(text, error = false) { $('large-message').textContent = text; $('large-message').dataset.error = String(error); }
function makeState(text = '') {
  return EditorState.create({ doc: text, extensions: [
    lineNumbers(), highlightActiveLine(), highlightActiveLineGutter(), drawSelection(), search(), oneDark,
    keymap.of([{ key: 'Mod-z', run: () => { historyPage(false); return true; } }, { key: 'Mod-Shift-z', run: () => { historyPage(true); return true; } }, { key: 'Mod-y', run: () => { historyPage(true); return true; } }, indentWithTab, ...defaultKeymap, ...searchKeymap]),
    readonly.of(EditorState.readOnly.of(busy || !page)), wrapping.of($('large-wrap').checked ? EditorView.lineWrapping : []),
    EditorView.contentAttributes.of({ 'aria-label': 'Source page text', spellcheck: 'false' }),
    EditorState.transactionFilter.of(transaction => {
      if (!transaction.docChanged) return transaction;
      if (!page || busy) return [];
      try {
        const changes = []; transaction.changes.iterChanges((from, to, _newFrom, _newTo, text) => changes.push({ from, to, text: text.toString() }));
        session.edit(page, changes, { commit: false }); return transaction;
      } catch (error) { message(error.message, true); return []; }
    }),
    EditorView.updateListener.of(update => { if (update.docChanged || update.selectionSet) updateStatus(); })
  ] });
}
const view = new EditorView({ state: makeState(), parent: $('large-editor'), dispatchTransactions: transactions => {
  const previous = page;
  const checkpoint = session ? { patches: new Map(session.patches), dirty: new Set(session.dirtyPages), bytes: session.patchBytes } : null;
  const undoBefore = [...undoPages], redoBefore = [...redoPages];
  try {
    for (const transaction of transactions) if (transaction.docChanged) {
      if (busy || !page) { view.update([]); return; }
      const changes = []; transaction.changes.iterChanges((from, to, _newFrom, _newTo, text) => changes.push({ from, to, text: text.toString() }));
      const next = session.edit(page, changes);
      remember(undoPages, { bytes: page.bytes, selection: transaction.startState.selection.main }); redoPages = []; page = next;
    }
    view.update(transactions);
  } catch (error) {
    if (checkpoint) { session.patches = checkpoint.patches; session.dirtyPages = checkpoint.dirty; session.patchBytes = checkpoint.bytes; }
    page = previous; undoPages = undoBefore; redoPages = redoBefore; view.update([]); message(error.message, true);
  }
} });
function historyPage(forward) {
  const from = forward ? redoPages : undoPages, to = forward ? undoPages : redoPages;
  if (busy || !page || !from.length) return false;
  try {
    const previous = from[from.length - 1], next = session.replacePageBytes(page, previous.bytes);
    remember(to, { bytes: page.bytes, selection: view.state.selection.main }); from.pop(); page = next;
    view.setState(makeState(next.text));
    view.dispatch({ selection: { anchor: Math.min(next.text.length, previous.selection.anchor), head: Math.min(next.text.length, previous.selection.head) }, scrollIntoView: true });
    updateStatus(); return true;
  } catch (error) { message(error.message, true); return false; }
}
function updateStatus() {
  const position = view.state.selection.main.head, line = view.state.doc.lineAt(position);
  $('large-cursor').textContent = `Page line ${line.number}, Col ${position - line.from + 1}`;
  $('large-dirty').textContent = session?.dirty ? '● Unsaved changes' : 'No unsaved changes';
  $('large-undo').disabled = busy || !undoPages.length; $('large-redo').disabled = busy || !redoPages.length;
  document.title = (session?.dirty ? '● ' : '') + (session?.file.name || 'Large-file editor') + ' — d0xd tools';
  if (page) {
    $('large-range').textContent = `Source bytes ${page.start}–${page.end} · inserted newlines: ${page.eol === '\r\n' ? 'CRLF' : page.eol === '\r' ? 'CR' : 'LF'}`;
    $('large-file-info').textContent = `${session.file.name} · ${(session.file.size / 1024 ** 2).toFixed(2)} MiB source · ${(session.outputSize / 1024 ** 2).toFixed(2)} MiB output`;
  }
}
function controls() {
  $('large-open').disabled = busy || !supported;
  for (const id of ['large-save', 'large-undo', 'large-redo', 'large-find', 'large-go', 'large-page']) $(id).disabled = busy || !session;
  $('large-prev').disabled = busy || !page || page.index === 0;
  $('large-next').disabled = busy || !page || page.index + 1 >= session.pages;
  view.dispatch({ effects: readonly.reconfigure(EditorState.readOnly.of(busy || !page)) });
  updateStatus();
}
function mount(next) {
  page = next; undoPages = []; redoPages = []; view.setState(makeState(next.text));
  $('large-page').value = String(next.index + 1); $('large-page').max = String(session.pages);
  $('large-page-count').textContent = '/ ' + session.pages; updateStatus();
}
async function openFile() {
  if (busy || !supported) return;
  if (session?.dirty && !confirm('Discard unsaved large-file edits and open another file?')) return;
  busy = true; controls();
  try {
    const [handle] = await window.showOpenFilePicker({ multiple: false });
    const candidate = new LargeFileSession(await handle.getFile()), first = await candidate.page(0);
    session = candidate; sourceHandle = handle; mount(first);
    message('Opened locally. Edits are staged in memory until Save as new file. Undo and search apply to the current page.');
  } catch (error) { if (error.name !== 'AbortError') message(error.message, true); }
  finally { busy = false; controls(); }
}
async function navigate(index) {
  if (busy || !session) return;
  busy = true; controls();
  try { mount(await session.page(index)); message('Loaded source page ' + (index + 1) + '. Edits on other pages remain staged; page undo history has reset.'); }
  catch (error) { $('large-page').value = String(page.index + 1); message(error.message, true); }
  finally { busy = false; controls(); view.focus(); }
}
async function save() {
  if (busy || !session) return;
  busy = saving = true; controller = new AbortController(); controls();
  try {
    const name = safeName(session.file.name || 'large-file.txt'), dot = name.lastIndexOf('.');
    const suggestedName = dot > 0 ? name.slice(0, dot) + '-edited' + name.slice(dot) : name + '-edited';
    const destination = await window.showSaveFilePicker({ suggestedName });
    if (typeof destination.isSameEntry !== 'function' || await destination.isSameEntry(sourceHandle)) throw new Error('Choose a different destination. Large-file mode never overwrites its source file.');
    const writable = await destination.createWritable();
    $('large-cancel').hidden = false; $('large-cancel').disabled = false; $('large-progress').hidden = false; $('large-progress').value = 0;
    message('Streaming the full result to ' + destination.name + '…');
    const written = await session.saveTo(writable, {
      signal: controller.signal,
      progress: (done, total) => { $('large-progress').value = total ? done * 100 / total : 100; message(`Saving ${destination.name}: ${Math.round($('large-progress').value)}% · ${done} / ${total} bytes`); },
      committing: () => { $('large-cancel').disabled = true; message('Finalizing the destination file…'); }
    });
    message(`Saved ${destination.name} (${written} bytes). The source file is untouched.`); updateStatus();
  } catch (error) { message(error.name === 'AbortError' ? 'Save canceled. Edits remain staged; the source file is untouched.' : error.message, error.name !== 'AbortError'); }
  finally { busy = saving = false; controller = null; $('large-cancel').hidden = true; $('large-progress').hidden = true; controls(); }
}
$('large-open').addEventListener('click', openFile); $('large-save').addEventListener('click', save);
$('large-cancel').addEventListener('click', () => { controller?.abort(); message('Canceling save…'); });
$('large-prev').addEventListener('click', () => navigate(page.index - 1)); $('large-next').addEventListener('click', () => navigate(page.index + 1));
$('large-go').addEventListener('click', () => navigate(Number($('large-page').value) - 1));
$('large-page').addEventListener('keydown', event => { if (event.key === 'Enter') { event.preventDefault(); navigate(Number($('large-page').value) - 1); } });
$('large-undo').addEventListener('click', () => { historyPage(false); view.focus(); }); $('large-redo').addEventListener('click', () => { historyPage(true); view.focus(); });
$('large-find').addEventListener('click', () => openSearchPanel(view));
$('large-wrap').addEventListener('change', () => view.dispatch({ effects: wrapping.reconfigure($('large-wrap').checked ? EditorView.lineWrapping : []) }));
window.addEventListener('keydown', event => {
  if (!(event.ctrlKey || event.metaKey) || event.altKey) return;
  if (event.key.toLowerCase() === 's') { event.preventDefault(); save(); }
  else if (['f', 'h'].includes(event.key.toLowerCase())) {
    event.preventDefault(); if (!session) return; openSearchPanel(view);
    if (event.key.toLowerCase() === 'h') view.dom.querySelector('input[name=replace]')?.focus();
  }
});
window.addEventListener('beforeunload', event => { if (session?.dirty || saving) { event.preventDefault(); event.returnValue = ''; } });
window.addEventListener('pagehide', () => controller?.abort());
if (!supported) message('Large-file editing requires file-system access in desktop Chrome/Edge over HTTPS or localhost. Use the normal editor in this browser.', true);
controls();
