# Local text editor

Open [tools.d0xd.com/editor/](https://tools.d0xd.com/editor/) for a browser text editor based on CodeMirror 6. The editor runs locally with bundled assets: no CDN, uploads, analytics or execution of document contents.

For UTF-8 files up to **1 GiB**, use the separate [paged large-file editor](large/README.md). It supports page editing and streamed Save As in desktop Chrome/Edge, with explicit page/history/memory limits. The normal editor below retains its full-document workflow.

## Editing

- Multiple tabs with individual undo/redo history, line numbers, bracket matching, folding, indentation and word wrap.
- Automatic highlighting from the filename, or manually choose plain text, PowerShell, Bash/shell, JSON, YAML, JavaScript/TypeScript, HTML, CSS, Python, SQL, XML or Markdown.
- Find / Replace includes regex, case-sensitive and whole-word search.
- Status bar shows line, column, line count, language, encoding, line endings and unsaved state. Filename and format controls apply to the active tab.
- Ctrl/Cmd+S saves; Shift+Ctrl/Cmd+S saves as; Ctrl/Cmd+O opens; Ctrl/Cmd+F finds; Ctrl/Cmd+H opens replacement. Tab indents. Native browser shortcuts can take priority on some platforms.

## Files and saving

Open UTF-8 (with or without BOM) or UTF-16 LE/BE with BOM. Other encodings and apparent binary files are rejected instead of silently replacing invalid characters. Opening is limited to 100 MiB per file, with up to 30 tabs and approximately 256 MiB of UTF-16 document text across tabs. Documents larger than 5 MiB of UTF-16 text use plain text without syntax highlighting or word wrap. Full-document editing, find/replace, undo and saving remain available. Large documents need substantial browser memory; on constrained devices use the paged editor. The text budget excludes undo history and temporary encoding buffers. Mixed line endings are reported on opening and normalized to the first detected type when saving. LF, CRLF and CR are selectable; Unicode and trailing newlines are retained.

In browsers supporting the File System Access API, Open files obtains file handles through the browser picker. Save can write to that file with browser permission; Save as requests a new destination. A successful write marks only the saved document version clean, retaining any edits made while saving.

Other browsers use file input plus downloads. Download copy is always available and never writes to the original. Download completion cannot be verified, so it leaves the unsaved indicator intact. Save format controls apply to all save methods. The editor prompts before discarding unsaved tabs and asks the browser to warn before leaving; browsers may suppress unload prompts, particularly on mobile.

## Draft recovery

Recovery is **off by default**. Enabling “Remember drafts on this device” stores the open documents' text, names, language and format in localStorage. Anyone with access to this browser profile may be able to read those drafts. Do not enable it for content you do not want stored on the device.

Up to 2 MiB of recovery data is written after edits, when the page becomes hidden and before leaving. Returning to the page offers Restore drafts or Delete drafts. Restored tabs are unsaved and do not retain file handles or permissions. Turning recovery off or using Delete saved drafts removes the stored documents and preference while leaving open tabs in memory. Browser storage limits, private browsing and crashes can prevent recovery; save important changes to files.

## Maintenance

Source: `src/app.mjs` and `src/files.mjs`. Build dependencies and exact versions are in `package.json` and `package-lock.json`. Run:

```sh
npm ci --prefix editor
npm run build --prefix editor
node --test tests/Test-BrowserEditor.mjs tests/Test-BrowserLargeEditor.mjs
```

Commit the generated `dist/editor.js`, `dist/large-editor.js` and `dist/LICENSES.txt`. CI rebuilds them and removes `editor/node_modules` before uploading the site artifact. The rest of the site remains static. No service worker is installed.

For optional browser integration tests, serve the repository on localhost and use an environment with Playwright and Chromium:

```sh
python3 -m http.server 8765 --bind 127.0.0.1
BROWSER_TEST_URL=http://127.0.0.1:8765 CHROMIUM_PATH=/usr/bin/chromium node tests/Test-BrowserEditorUI.cjs
```

These tests use synthetic files and mocked writable handles: no real user file is overwritten. Screenshots are saved under `/tmp`. The editor's CSP allows inline styles for CodeMirror's generated styles and positioning while retaining self-hosted scripts, blocked network connections and disabled embedded objects. Third-party license texts are included in `dist/LICENSES.txt`.

To verify the full regular-editor limit with Chromium and synthetic files, serve the repository and run `node tests/Test-BrowserEditor100MiBUI.cjs`. This checks a real 100 MiB file, edits, undo/redo, a byte-exact Save As, and oversized-file rejection.
