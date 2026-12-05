# Large-file editor

The [large-file editor](https://tools.d0xd.com/editor/large/) supports **editing and saving UTF-8 files up to 1 GiB** without loading the complete document into CodeMirror.

This mode requires the File System Access APIs available in desktop Chrome/Edge over HTTPS or localhost. Other browsers can use the [normal editor](https://tools.d0xd.com/editor/) for smaller files. Large-file mode does not silently fall back to a huge in-memory download.

## Editing pages

Open one local file and navigate its original source pages using Previous, Next or the page-number field. Source pages are approximately 256 KiB; boundaries move slightly to avoid splitting UTF-8 characters or CRLF pairs. CodeMirror displays only the current page as plain text. Line/column numbers are relative to that page, not the whole file.

Edits are staged automatically in memory. Navigating away from a page retains its edits, but resets its undo history. Undo/redo stores at most 20 byte-aware page snapshots, preserving mixed line endings and BOM bytes. Find/replace (including regex), indentation and word wrap apply to the **current page only**. Whole-file search/replace and whole-file undo are outside this mode's scope.

Untouched bytes are copied exactly. Inserted line breaks follow the first line-ending style detected in the source page. A leading UTF-8 BOM is retained. The editor validates each loaded page; saving validates UTF-8 throughout the complete output before committing the destination, so invalid data on an unvisited page can stop a save. Apparent binary data and invalid UTF-8 are rejected. There is no UTF-16 conversion in this mode.

Limits:

- Source and resulting files: 1 GiB (1,073,741,824 bytes).
- Edited page: 1 MiB. A large paste that exceeds this is rejected before staging it.
- Staged replacement bytes: 32 MiB. Unchanged page prefixes/suffixes are omitted, so small changes across many pages need little memory. Saved comparison baselines can retain up to another 32 MiB; current-page history and mappings are also bounded separately.
- Only one large file is open at a time. No document text, file permission or draft is persisted in browser storage.

If staged changes reach the memory budget, save a copy and reopen it to continue. Pages follow the original file's byte positions; insertions/deletions do not renumber source pages. Saving a copy does not replace the source snapshot used for subsequent edits.

## Streamed Save As

Save as new file asks for a destination and explicitly rejects the original source handle. The complete result is streamed in writes no larger than 1 MiB: unchanged source spans are read in chunks, and staged patches are inserted between them. The application never creates a 1 GiB output string or Blob. A progress indicator and cancellation control remain available while copying.

The writable stream is aborted on cancellation or failure, and staged changes remain available. A browser may leave an empty newly created destination entry after cancellation. Once final commit begins, cancellation is disabled. Browser permissions govern writing to a new or existing different destination. The source file is never written by this mode.

Changes are marked saved only after the destination closes successfully. A snapshot of staged patches ensures any later changes remain unsaved. Source changes made by another application can invalidate the browser's file snapshot and cause saving to fail; no silent reload is attempted.

## Privacy and lifecycle

There are no uploads, network APIs or draft recovery. Leaving the page loses unsaved staged edits; the application asks the browser to warn before leaving while dirty or saving, although browsers can suppress unload prompts. All syntax is edited as text and is never executed.

## Build and verification

Maintain `editor/src/large-app.mjs` and `editor/src/large-files.mjs`. The normal editor and large-file editor have separate bundled entry points, built using the same locked CodeMirror dependencies:

```sh
npm ci --prefix editor
npm run build --prefix editor
node --test tests/Test-BrowserEditor.mjs tests/Test-BrowserLargeEditor.mjs
```

Commit `editor/dist/large-editor.js` alongside other generated editor assets. Core tests include a virtual 1 GiB source, bounded read/write sizes, UTF-8/CRLF boundaries, byte-preserving edits/undo, cancellation, write failure and saved-state snapshots.

Optional browser validation requires Playwright, Chromium, a local HTTP server and at least 3 GiB free temporary disk space:

```sh
python3 -m http.server 8765 --bind 127.0.0.1
BROWSER_TEST_URL=http://127.0.0.1:8765 CHROMIUM_PATH=/usr/bin/chromium node tests/Test-BrowserLargeEditorUI.cjs
```

The browser suite uses a real synthetic 1 GiB UTF-8 source and a native browser-filesystem destination in a regular temporary browser profile. Permission pickers are mocked; source reads and destination writes are real. It checks distant-page edits, undo/redo, bounded writes, UI responsiveness, source protection, cancel/failure and unsupported browsers. Temporary fixtures and the browser profile are removed afterward. No user files are overwritten.
