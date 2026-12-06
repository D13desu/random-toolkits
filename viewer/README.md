# Local file investigation workbench

Open `/viewer/#evtx`, `/viewer/#logs` or `/viewer/#csv`. Choose or drop local files and select **Open locally**. Parsing, filtering and exports happen in a disposable Web Worker on the device. There are no uploads, analytics, remote parser assets or draft storage. Text and XML are inserted as text nodes, never HTML.

## Windows events

This is an independently implemented JavaScript EVTX/BinXML reader in `evtx.mjs`. It does **not** incorporate the linked EVTX project's parser, its WebAssembly module, or any other EVTX parser library. The project is used only as a source of licensed public test files.

Format references: [Microsoft MS-EVEN6](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-even6/) and the [libyal EVTX format documentation](https://github.com/libyal/libevtx/blob/main/documentation/Windows%20XML%20Event%20Log%20(EVTX).asciidoc). No implementation code is copied from either project.

Supports standard EVTX 3.1/3.2 file/chunk/record framing, chunk-relative name and template references, shared templates, normal/optional substitutions, nested BinXML, UTF-16 strings, ASCII ANSI strings, integer/float/boolean/binary/GUID/SID/time values and common typed arrays. Exact 64-bit values are retained as decimal/hex strings. Multiple files can be queried as a time-sorted timeline. Timestamps retain their encoded UTC precision; time-range filters operate at JavaScript millisecond precision. Details show decoded XML, including System and EventData/UserData fields. The XML is reconstructed from BinXML, not a byte-for-byte source text document.

The viewer does not render provider message DLL resources, resolve `%%` message references, recover deleted records, acquire live Windows logs, or interpret arbitrary legacy ANSI code pages. Unsupported tokens/types/complex array placements and damaged records produce visible warnings; the reader does not guess. CRC-32 mismatches, dirty files, missing declared chunks and truncated chunks are reported. This is an investigation aid, not a validated forensic replacement for Windows Event Viewer. Review warnings before interpreting the results.

Bounds include 64 nesting levels, 100,000 token/expanded-node operations per record, 4,096 substitutions per template instance, 512-character XML names and 1 MiB decoded XML per event. References must stay within their chunk and inline data must stay within its containing record/value. Cyclic template references are rejected.

## Text logs

UTF-8 and BOM-marked UTF-16 LE/BE. NUL-containing or malformed text is rejected. Levels are inferred from common literal words (ERROR/WARN/etc.); this is a visual aid, not application-specific semantic parsing. Only ISO timestamps with an explicit zone are recognized; timezone-less lines remain searchable but are excluded by date filters. Full selected-line details include nearby lines from the same source, with bounded context previews. JSONL stays as original text, so numeric identifiers are not rounded by JSON conversion.

## CSV and TSV

Independent strict delimited-text reader supporting quoted delimiters, doubled quotes, multiline fields, CRLF/LF/CR, comma/semicolon/tab delimiters and optional headers. Auto detection counts delimiters outside quotes in the first logical row (up to 64 KiB); select a delimiter explicitly if ambiguous. Duplicate headers are retained positionally, and ragged rows are reported without dropping cells. Up to 100 columns, 512-character column names and 1 MiB per field. Values remain strings. Click headings to sort; JSON exports preserve column names and positional values.

CSV exports quote every field and prefix spreadsheet formula-like values with an apostrophe. JSON exports retain original text values. The exported subset follows the most recently applied filters, not unsubmitted edits in filter boxes.

## Navigation and search highlights

Select a record and use Up/Down in the table or detail pane to inspect the previous/next record in the applied filtered order, including across page boundaries. Arrow keys in form fields keep their normal editing behavior. Applied Search loaded data matches are highlighted case-insensitively in visible cells and full details, using text nodes and mark elements. Literal punctuation and Unicode are retained; no regular expression or HTML is interpreted. Highlighting is bounded to 2,000 marks per table page and 2,000 in details to keep large records responsive. Copying and exporting preserve plain text.

## Limits and lifecycle

Up to eight files, 50 MiB each / 100 MiB combined. CSV opens one file at a time. Up to 50,000 loaded records and 64 MiB of decoded payload; these limits exclude indexing, parser trees, source text and browser overhead. Desktop browsers are recommended. EVTX input is read in 64 KiB chunks. Log/CSV files are decoded in memory. Partial loading and parse problems are always reported. The table shows at most 100 records per page; cell previews are limited to 500 characters, while details/exports retain complete values. Exports are limited to 32 MiB.

Cancel, Clear, changing viewers and leaving the page terminate the worker and release loaded evidence. A load has a 120-second deadline; other operations have 20 seconds. Timeout/worker failure requires reopening the files. Original files are never modified.

## Optional offline use

**Prepare for offline use** explicitly installs a Service Worker scoped to `/viewer/`. Its allowlist caches only application HTML, JavaScript, CSS and help. Evidence files, file names, filters, parsed records and exports are not cached or persisted. Prepare while online, then bookmark the page. App assets use network-first retrieval with a cached fallback; this requires HTTPS or localhost. This does not make the rest of the toolkit offline-capable.

## Validation

`node --test tests/Test-FileViewers.mjs` checks public EVTX fixtures, exact metadata/XML, integer/time precision, chunk corruption/truncation, bounded mutation handling, CSV quoting and filtering/export behavior.

Serve the repository and run `node tests/Test-FileViewersUI.cjs` with Playwright/Chromium installed. The browser test opens real EVTX files, queries multiple files, inspects XML, exports filtered results, exercises CSV/log viewers and cancellation, verifies mobile width and explicit offline reload, and checks for external requests or unintended storage. Test files are public/synthetic, never client evidence.
