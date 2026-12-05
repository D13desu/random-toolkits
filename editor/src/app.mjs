import { basicSetup } from 'codemirror';
import { EditorState, Compartment } from '@codemirror/state';
import { EditorView, keymap } from '@codemirror/view';
import { indentWithTab, undo, redo } from '@codemirror/commands';
import { openSearchPanel } from '@codemirror/search';
import { StreamLanguage, indentUnit } from '@codemirror/language';
import { oneDark } from '@codemirror/theme-one-dark';
import { javascript } from '@codemirror/lang-javascript';
import { json } from '@codemirror/lang-json';
import { html } from '@codemirror/lang-html';
import { css } from '@codemirror/lang-css';
import { python } from '@codemirror/lang-python';
import { yaml } from '@codemirror/lang-yaml';
import { markdown } from '@codemirror/lang-markdown';
import { powerShell } from '@codemirror/legacy-modes/mode/powershell';
import { shell } from '@codemirror/legacy-modes/mode/shell';
import { sql } from '@codemirror/legacy-modes/mode/sql';
import { xml } from '@codemirror/legacy-modes/mode/xml';
import { MAX_FILE_BYTES, MAX_OPEN_BYTES, MAX_DRAFT_BYTES, decodeFile, encodeFile, detectLanguage, safeName, validateDrafts } from './files.mjs';

const $ = id => document.getElementById(id);
const language = new Compartment(), wrapping = new Compartment(), indentation = new Compartment();
const tabs = [];
let active, counter = 0, view, saving = false, draftTimer, pendingRecovery = false;
const DRAFT_KEY = 'd0xd-editor-drafts-v1', PREF_KEY = 'd0xd-editor-recovery';
const label = key => ({ text: 'Plain text', powershell: 'PowerShell', shell: 'Bash / Shell', javascript: 'JavaScript', typescript: 'TypeScript', json: 'JSON', yaml: 'YAML', html: 'HTML', css: 'CSS', python: 'Python', sql: 'SQL', xml: 'XML', markdown: 'Markdown' })[key];
const resolvedLanguage = tab => tab.language === 'auto' ? detectLanguage(tab.name) : tab.language;
function extension(tab) {
  if (tab.large) return [];
  switch (resolvedLanguage(tab)) {
    case 'javascript': return javascript({ jsx: true });
    case 'typescript': return javascript({ typescript: true, jsx: true });
    case 'json': return json(); case 'html': return html(); case 'css': return css();
    case 'python': return python(); case 'yaml': return yaml(); case 'markdown': return markdown();
    case 'powershell': return StreamLanguage.define(powerShell);
    case 'shell': return StreamLanguage.define(shell);
    case 'sql': return StreamLanguage.define(sql({}));
    case 'xml': return StreamLanguage.define(xml);
    default: return [];
  }
}
function message(text, error = false) { $('message').textContent = text; $('message').dataset.error = String(error); }
function isDirty(tab) {
  return tab.recovered || !tab.state.doc.eq(tab.savedDoc) || tab.name !== tab.savedName || tab.encoding !== tab.savedEncoding || tab.eol !== tab.savedEol;
}
function indent() { return $('indent').value === 'tab' ? '\t' : ' '.repeat(Number($('indent').value)); }
function totalSize() { return tabs.reduce((size, tab) => size + tab.state.doc.length * 2, 0); }
function scheduleDrafts() {
  clearTimeout(draftTimer);
  if ($('recovery').checked && !pendingRecovery) draftTimer = setTimeout(writeDrafts, 500);
}
function writeDrafts() {
  if (!$('recovery').checked || pendingRecovery) return;
  try {
    if (totalSize() / 2 > MAX_DRAFT_BYTES) throw new Error('Large documents exceed the 2 MiB recovery limit; save your files.');
    const data = JSON.stringify({ version: 1, savedAt: new Date().toISOString(), tabs: tabs.map(tab => ({ name: tab.name, text: tab.state.doc.toString(), encoding: tab.encoding, eol: tab.eol, language: tab.language })) });
    if (new TextEncoder().encode(data).length > MAX_DRAFT_BYTES) throw new Error('Drafts exceed the 2 MiB recovery limit; current changes were not stored. Save your files.');
    localStorage.setItem(DRAFT_KEY, data);
    return true;
  } catch (error) { message('Draft recovery: ' + error.message, true); return false; }
}
function clearDrafts() {
  clearTimeout(draftTimer);
  try { localStorage.removeItem(DRAFT_KEY); localStorage.removeItem(PREF_KEY); }
  catch { message('Browser storage is unavailable.', true); return; }
  pendingRecovery = false; $('recovery').checked = false; $('recovery-banner').hidden = true;
  message('Saved drafts deleted. Open documents are still in memory.');
}
function drawTabs() {
  const focused = document.activeElement?.dataset?.tab;
  $('tabs').replaceChildren(...tabs.map(tab => {
    const wrapper = document.createElement('div'); wrapper.className = 'document-tab' + (tab === active ? ' active' : '');
    const button = document.createElement('button'); button.type = 'button'; button.role = 'tab';
    button.id = 'tab-' + tab.id; button.dataset.tab = tab.id; button.setAttribute('aria-controls', 'editor');
    button.setAttribute('aria-selected', String(tab === active)); button.tabIndex = tab === active ? 0 : -1;
    button.textContent = (isDirty(tab) ? '● ' : '') + tab.name; button.title = tab.name + (isDirty(tab) ? ' — unsaved changes' : '');
    button.addEventListener('click', () => activate(tab));
    button.addEventListener('keydown', event => {
      let index = tabs.indexOf(tab);
      if (event.key === 'ArrowRight') index = (index + 1) % tabs.length;
      else if (event.key === 'ArrowLeft') index = (index + tabs.length - 1) % tabs.length;
      else if (event.key === 'Home') index = 0;
      else if (event.key === 'End') index = tabs.length - 1;
      else return;
      event.preventDefault(); activate(tabs[index]); $('tab-' + tabs[index].id).focus();
    });
    const close = document.createElement('button'); close.type = 'button'; close.className = 'tab-close'; close.textContent = '×';
    close.setAttribute('aria-label', 'Close ' + tab.name); close.addEventListener('click', () => closeTab(tab));
    wrapper.append(button, close); return wrapper;
  }));
  if (focused && document.getElementById('tab-' + focused)) document.getElementById('tab-' + focused).focus();
}
function updateStatus() {
  if (!active || !view) return;
  const position = view.state.selection.main.head, line = view.state.doc.lineAt(position);
  $('cursor').textContent = `Ln ${line.number}, Col ${position - line.from + 1} · ${view.state.doc.lines} lines`;
  $('document-info').textContent = `${active.large ? 'Plain text (large document)' : label(resolvedLanguage(active))} · ${active.encoding.toUpperCase()} · ${active.eol}`;
  $('save-state').textContent = isDirty(active) ? '● Unsaved changes' : 'No unsaved changes';
  document.title = (isDirty(active) ? '● ' : '') + active.name + ' — d0xd editor';
}
function createTab({ name, text = '', encoding = 'utf-8', eol = 'LF', language: mode = 'auto', handle = null, recovered = false } = {}) {
  if (tabs.length >= 30) throw new Error('Open up to 30 tabs. Close a tab first.');
  if (totalSize() + text.length * 2 > MAX_OPEN_BYTES) throw new Error('Open documents are limited to 256 MiB of document text. Close a tab first.');
  const tab = { id: String(++counter), name: safeName(name || `Untitled-${counter}.txt`), encoding, eol, language: mode, handle, recovered, large: text.length * 2 > 5 * 1024 * 1024 };
  tab.state = EditorState.create({ doc: text, extensions: [
    basicSetup, oneDark, EditorState.tabSize.of(4),
    EditorState.transactionFilter.of(transaction => {
      if (transaction.docChanged && totalSize() - (active?.state.doc.length || 0) * 2 + transaction.newDoc.length * 2 > MAX_OPEN_BYTES) {
        message('Open documents are limited to 256 MiB of document text. Close a tab or reduce this edit.', true); return [];
      }
      return transaction;
    }),
    EditorView.theme({ '&': { backgroundColor: '#101418' }, '.cm-gutters': { backgroundColor: '#131b22', color: '#8096a7' }, '.cm-activeLine': { backgroundColor: '#20334555' } }),
    language.of(extension(tab)), wrapping.of(!tab.large && $('wrap').checked ? EditorView.lineWrapping : []), indentation.of(indentUnit.of(indent())),
    keymap.of([indentWithTab]),
    EditorView.contentAttributes.of({ 'aria-label': 'Document text', spellcheck: 'false' }),
    EditorView.updateListener.of(update => {
      if (!active) return;
      active.state = update.state;
      if (update.docChanged) { drawTabs(); scheduleDrafts(); }
      if (update.docChanged || update.selectionSet || update.focusChanged) updateStatus();
    })
  ] });
  tab.savedDoc = tab.state.doc; tab.savedName = tab.name; tab.savedEncoding = encoding; tab.savedEol = eol;
  tabs.push(tab); activate(tab); scheduleDrafts(); return tab;
}
function activate(tab) {
  if (active && view) active.state = view.state;
  active = tab;
  if (!view) view = new EditorView({ state: tab.state, parent: $('editor') });
  else view.setState(tab.state);
  view.dispatch({ effects: [wrapping.reconfigure(!active.large && $('wrap').checked ? EditorView.lineWrapping : []), indentation.reconfigure(indentUnit.of(indent()))] });
  $('wrap').disabled = $('language').disabled = tab.large;
  $('filename').value = tab.name; $('language').value = tab.language; $('encoding').value = tab.encoding; $('eol').value = tab.eol;
  $('editor').setAttribute('aria-labelledby', 'tab-' + tab.id);
  drawTabs(); updateStatus(); view.focus();
}
function closeTab(tab) {
  if (isDirty(tab) && !confirm(`Discard unsaved changes to ${tab.name}?`)) return;
  const index = tabs.indexOf(tab); tabs.splice(index, 1);
  if (tab === active) {
    // Do not copy the closing document's state into its replacement.
    active = null;
    if (tabs.length) activate(tabs[Math.min(index, tabs.length - 1)]);
    else createTab();
  } else drawTabs();
  scheduleDrafts();
}
async function openFile(file, handle = null) {
  if (file.size > MAX_FILE_BYTES) throw new Error(`${file.name}: the normal editor opens files up to 100 MiB. Use the Large-file mode link for UTF-8 files up to 1 GiB in desktop Chrome/Edge.`);
  const decoded = decodeFile(new Uint8Array(await file.arrayBuffer()));
  const tab = createTab({ name: file.name, ...decoded, handle });
  message(decoded.mixed ? `${file.name}: mixed line endings. Saving will normalize them to ${decoded.eol}.` : `Opened ${file.name} locally.${tab.large ? ' Highlighting and wrapping are disabled for large documents.' : ''}`);
}
async function openFiles() {
  if (!window.showOpenFilePicker) { $('file-input').click(); return; }
  try {
    const handles = await window.showOpenFilePicker({ multiple: true });
    for (const handle of handles) {
      try { await openFile(await handle.getFile(), handle); }
      catch (error) { message(error.message, true); }
    }
  } catch (error) { if (error.name !== 'AbortError') message(error.message, true); }
}
function downloadCopy() {
  try {
    if ($('filename').value !== active.name) metadataChanged();
    const bytes = encodeFile(view.state.doc.toString(), active.encoding, active.eol);
    const url = URL.createObjectURL(new Blob([bytes], { type: 'application/octet-stream' }));
    const link = document.createElement('a'); link.href = url; link.download = safeName(active.name); link.click();
    setTimeout(() => URL.revokeObjectURL(url), 30000);
    message('Download started. The original file is untouched; the tab stays marked unsaved because download completion cannot be verified.');
  } catch (error) { message(error.message, true); }
}
async function saveFile(as = false) {
  if (saving) return;
  if ($('filename').value !== active.name) metadataChanged();
  const tab = active;
  if (!tab.handle && !window.showSaveFilePicker || as && !window.showSaveFilePicker) { downloadCopy(); return; }
  const snapshot = { doc: view.state.doc, name: tab.name, encoding: tab.encoding, eol: tab.eol };
  saving = true; $('save').disabled = $('save-as').disabled = true;
  try {
    const handle = as || !tab.handle ? await window.showSaveFilePicker({ suggestedName: safeName(tab.name) }) : tab.handle;
    const writable = await handle.createWritable();
    try { await writable.write(encodeFile(snapshot.doc.toString(), snapshot.encoding, snapshot.eol)); await writable.close(); }
    catch (error) { try { await writable.abort(); } catch {} throw error; }
    tab.handle = handle; tab.savedDoc = snapshot.doc; tab.savedEncoding = snapshot.encoding; tab.savedEol = snapshot.eol; tab.recovered = false;
    if (tab.name === snapshot.name) tab.name = safeName(handle.name);
    tab.savedName = safeName(handle.name);
    if (active === tab) { $('filename').value = tab.name; view.dispatch({ effects: language.reconfigure(extension(tab)) }); }
    drawTabs(); updateStatus(); scheduleDrafts(); message(`Saved ${handle.name}.`);
  } catch (error) { message(error.name === 'AbortError' ? 'Save canceled. Your changes remain in the editor.' : 'Save failed: ' + error.message, error.name !== 'AbortError'); }
  finally { saving = false; $('save').disabled = $('save-as').disabled = false; }
}
function find(replace = false) {
  openSearchPanel(view);
  if (replace) view.dom.querySelector('input[name=replace]')?.focus();
}
function metadataChanged() {
  active.name = safeName($('filename').value); $('filename').value = active.name;
  active.encoding = $('encoding').value; active.eol = $('eol').value; active.language = $('language').value;
  view.dispatch({ effects: language.reconfigure(extension(active)) }); drawTabs(); updateStatus(); scheduleDrafts();
}
for (const id of ['filename', 'language', 'encoding', 'eol']) $(id).addEventListener('change', metadataChanged);
$('new').addEventListener('click', () => { try { createTab(); message('New local document.'); } catch (error) { message(error.message, true); } });
$('open').addEventListener('click', openFiles);
$('file-input').addEventListener('change', async () => {
  const files = [...$('file-input').files]; $('file-input').value = '';
  for (const file of files) { try { await openFile(file); } catch (error) { message(error.message, true); } }
});
$('save').addEventListener('click', () => saveFile()); $('save-as').addEventListener('click', () => saveFile(true));
$('download').addEventListener('click', downloadCopy);
$('undo').addEventListener('click', () => { undo(view); view.focus(); }); $('redo').addEventListener('click', () => { redo(view); view.focus(); });
$('find').addEventListener('click', () => find());
$('wrap').addEventListener('change', () => view.dispatch({ effects: wrapping.reconfigure(!active.large && $('wrap').checked ? EditorView.lineWrapping : []) }));
$('indent').addEventListener('change', () => view.dispatch({ effects: indentation.reconfigure(indentUnit.of(indent())) }));
$('recovery').addEventListener('change', () => {
  if (!$('recovery').checked) { clearDrafts(); return; }
  try { localStorage.setItem(PREF_KEY, 'on'); if (writeDrafts()) message('Draft recovery enabled. Open document text will be stored in this browser on this device.'); }
  catch { $('recovery').checked = false; message('Draft recovery could not be enabled: browser storage is unavailable.', true); }
});
$('delete-drafts').addEventListener('click', clearDrafts); $('dismiss-drafts').addEventListener('click', clearDrafts);
$('restore-drafts').addEventListener('click', () => {
  try {
    const recovered = validateDrafts(localStorage.getItem(DRAFT_KEY) || '');
    if (tabs.some(isDirty) && !confirm('Replace the current open tabs with recovered drafts? Unsaved edits in these tabs will be discarded.')) return;
    tabs.splice(0); active = null; pendingRecovery = false;
    for (const tab of recovered) createTab({ ...tab, recovered: true });
    $('recovery-banner').hidden = true; message('Drafts restored as unsaved documents. File permissions are not stored; save each document to a file.');
  } catch (error) { message('Draft recovery failed: ' + error.message, true); }
});
window.addEventListener('keydown', event => {
  if (!(event.ctrlKey || event.metaKey) || event.altKey) return;
  switch (event.key.toLowerCase()) {
    case 's': event.preventDefault(); saveFile(event.shiftKey); break;
    case 'o': event.preventDefault(); openFiles(); break;
    case 'n': event.preventDefault(); try { createTab(); } catch (error) { message(error.message, true); } break;
    case 'f': event.preventDefault(); find(); break;
    case 'h': event.preventDefault(); find(true); break;
  }
});
window.addEventListener('beforeunload', event => {
  if ($('filename').value !== active.name) metadataChanged();
  writeDrafts();
  if (tabs.some(isDirty)) { event.preventDefault(); event.returnValue = ''; }
});
document.addEventListener('visibilitychange', () => { if (document.hidden) writeDrafts(); });
try {
  if (localStorage.getItem(PREF_KEY) === 'on') {
    $('recovery').checked = true; pendingRecovery = Boolean(localStorage.getItem(DRAFT_KEY));
    $('recovery-banner').hidden = !pendingRecovery;
  }
} catch { message('Browser storage unavailable. Editing works without draft recovery.'); }
createTab();
if (!window.showSaveFilePicker) {
  $('save').textContent = 'Download copy'; $('save-as').hidden = true; $('download').hidden = true;
  $('save-help').textContent = 'This browser uses downloads to save copies. Original files are never overwritten. Downloaded tabs stay marked unsaved. Scripts and HTML are never executed.';
}
