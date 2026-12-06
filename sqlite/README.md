# Local SQLite viewer

Open `/sqlite/`. Uses the official **SQLite 3.54.1 WebAssembly** engine (`@sqlite.org/sqlite-wasm` pinned to `3.54.1-build1`), self-hosted with no CDN requests. The engine is loaded only after **Open locally**. It runs in a disposable module worker; there is no server database, OPFS database, localStorage database or evidence cache.

## Opening and WAL snapshots

Choose an unencrypted SQLite 3 `.db`, `.sqlite`, `.sqlite3` or `.db3` file. Extension is only a picker hint; the header/page size is validated. An optional matching `database-name-wal` file can be selected. **Combined input and recovered snapshot limits are 100 MiB.** SQLCipher/encrypted databases, rollback-journal recovery and fragmented/damaged-page recovery are unsupported.

Copy the database and WAL together from a consistent capture. The viewer cannot make a live application's files consistent. No `-shm` file is needed: the WAL is scanned directly, validating its header, format version, page size, salts and rolling checksums. Only frames through the last valid commit are applied to a private memory copy. Uncommitted/incomplete/stale tail bytes are ignored with an explicit observation. A bad header or invalid frame chain before any commit fails rather than guessing. Checksums do not prove that the selected WAL belongs to the selected database; a filename mismatch is flagged. An empty WAL uses the main file with a note.

When no WAL is supplied, the viewer always warns that recent commits may be absent. Main-file-only viewing is a checkpoint snapshot, not an assurance of current application state. The original database and WAL are never modified. The standalone memory copy normalises journal-mode bytes to rollback mode; a recovered WAL snapshot also sets the committed page count and header count validity so it can be opened without a WAL VFS. Source hashes always describe the untouched original bytes, not this private working copy.

## Browsing and SQL

- Select tables/views and choose **Browse selected**. Browse pages contain 100 rows, with literal case-insensitive text filtering across non-hidden columns and optional column/direction sorting. Filters are bound values and identifiers are quoted. Default order is SQLite's returned order; choose a sort column for repeatable paging where values are unique.
- Columns (including generated-column metadata), CREATE SQL, index names/uniqueness and foreign keys are available in the schema panel after browsing. Up to 2,000 tables/views and 256 columns are supported. `PRAGMA index_xinfo('index-name')` can inspect indexed columns from the SQL box.
- **Count rows** counts the whole selected table/view, independently of the browse filter. It is explicit because large counts or views can be slow.
- Run one read-only SELECT/WITH/EXPLAIN statement up to 64 KiB. Read-only metadata PRAGMAs (`table_info`, `table_xinfo`, `index_list`, `index_xinfo`, `foreign_key_list`) are allowed. Other PRAGMAs, transaction commands, attachments, extension/file helpers and writes are rejected.
- Read-only enforcement combines SQLite's read-only deserialisation, `query_only`, defensive/untrusted-schema mode, a SQLite authorizer and `sqlite3_stmt_readonly`. It does not rely on a SELECT keyword regex. No user-defined JS SQL functions or extensions are installed. Corrupt databases or unsupported virtual tables can produce SQLite errors.
- Queries retain at most 10,000 rows or approximately 8 MiB of display data. SQL results paginate locally at 100 rows. Refine the query when a result limit is reached. Empty results still show column names. SQLite value-size limit is 32 MiB; complex expressions and compound statements have further bounded engine limits.
- Integers are exact decimal strings, including signed 64-bit values. NULL remains a distinct cell type. Non-finite real values are represented as strings for JSON compatibility. Text cell previews are capped at 64 KiB and marked when truncated; UTF-8 clipping avoids incomplete final code points.

## BLOBs and exports

Click a cell for its retained value or BLOB hex preview. BLOB previews retain at most 256 bytes. Explicit **Download BLOB bytes** returns the exact retained value as an inert `.bin` download. Retention is limited to 16 MiB per BLOB and 32 MiB per result; larger/unretained values show their byte count and preview but cannot be downloaded. Running another data query replaces retained BLOBs. No BLOB/image/script is automatically opened or executed.

CSV and JSON export **loaded result rows**, not an entire table beyond current paging/result limits. Browse exports contain the current 100-row page; SQL exports contain all retained query rows. JSON includes source hashes, SQL, ordered column names and typed cell objects, preserving duplicate result column names and integer precision. BLOBs export as preview metadata, not full binary payloads; text truncation is flagged. CSV BLOB values are labelled previews. Spreadsheet-safe CSV text is on by default and prefixes potentially active text/header fields with an apostrophe; switch it off for byte-preserving text values. Numeric CSV strings remain exact in the file, but spreadsheet applications may round large integers—use typed JSON to preserve them on import.

## Cancellation and privacy

The main thread stays responsive. Cancel or the 45-second watchdog terminates the worker. Cancelling a query automatically opens a fresh read-only snapshot of the same selected files so browsing can resume; prior results are discarded. Cancelling during initial opening simply stops it. Clear, file changes and leaving the page release the engine/results. SQL, filenames and extracted content stay local. Exports can contain sensitive database values; they are not redacted.

WebAssembly-capable modern browsers are required. The CSP permits Wasm compilation but not JavaScript eval, active input markup or external network destinations. Runtime assets are roughly 1.5 MiB before HTTP compression. Ordinary browser asset caching may reuse code; there is no application-managed evidence persistence.

## Build and verification

`npm ci --prefix browser && npm run build --prefix browser` copies the pinned official browser ESM and unchanged WASM to `sqlite/vendor/`; do not hand-edit them. The original ESM retains SQLite and Emscripten license notices. SQLite-origin C/JS is public domain; npm packaging declares Apache-2.0; Emscripten runtime is MIT/NCSA. Full Apache and Emscripten notices are in `licenses/`, with provenance links in `vendor/NOTICE.txt`. Upstream SQLite source ID is recorded at the top of the vendor ESM. Update the exact package pin, build guard, documentation/version checks and regenerate assets together.

CI runs `node --test tests/Test-Sqlite.mjs` using the pinned official Node build of the same engine. Fixtures include a native Python SQLite WAL capture with known checkpointed and committed rows, generated by `tests/fixtures/sqlite/generate.py`. All fixtures are synthetic.

`node tests/Test-SqliteUI.cjs` runs Chromium against a local site on port 8765 (`BROWSER_TEST_URL` overrides the origin). It exercises the real browser engine, lazy loading, schema, pagination/filter/count, exact integers, BLOB/CSV/JSON downloads, write rejection, real query cancellation/reopening, WAL recovery, clear, mobile layout and local-only requests/storage behaviour.
