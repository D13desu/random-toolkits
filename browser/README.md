# Local browser tools

The root `index.html` is the GitHub Pages homepage. `style.css` supplies the responsive layout; `app.mjs` handles the interface; `tools.mjs` contains pure transformations; `diff-client.mjs` manages disposable module workers and `diff-engine.mjs` wraps a self-hosted jsdiff Myers engine. No bundler, package install, remote assets, analytics, network API or input storage is required in production. The page's content security policy blocks network connections and permits same-origin scripts, styles and workers only. Clipboard writes require an explicit Copy action; clipboard reads are never requested.

Utilities:

- Subnet calculator at `/#cidr`: inspect IPv4/CIDR or size a subnet from device, gateway and extra usable-address requirements. Sizing always reserves network and broadcast addresses and chooses the smallest standard LAN (`/30` through `/0`); gateways count as usable addresses. Shows capacity, spare addresses and why the next smaller subnet fails. An optional IPv4 address identifies the containing subnet and ranges; no network is allocated automatically. Forward mode supports `/31` point-to-point links and `/32` host routes explicitly. Cloud-provider reservations are outside standard IPv4 capacity. Arithmetic stays local and does not enumerate addresses.
- YAML formatting at `/#yaml`: validates syntax and duplicate keys, formats block collections with 2-space indentation, and preserves comments, anchors, document boundaries and large integers. Accepts multiple documents. Unknown tags are reported rather than silently interpreted. Uses the self-hosted `yaml` parser without converting documents to JavaScript objects or expanding aliases. Up to 1 MiB in a disposable worker with a 10-second deadline; input changes, Clear, navigation and tool switching cancel pending work.
- JSON formatting/minification. Invalid JSON and numbers outside JavaScript's safe integer/finite range are rejected to avoid silently changing large numeric identifiers; represent those IDs as strings.
- Diff Checker displays a virtualized unified view with before/after line numbers, red removed lines and green added lines. Pasted comparisons emphasize changed words in paired replacement lines; word matching is limited to 4,000-character lines, 200 edits/spans and 4 ms per pair, falling back to whole-line colors. Visible previews are capped at 4,000 characters, while Copy result and Download full comparison retain the complete plain-text diff. Input text is inserted as text nodes and never interpreted as HTML.
- Line comparison uses jsdiff’s Myers algorithm in a dedicated Web Worker, without the previous 1,000-line cap or quadratic table. Up to 2 MiB of UTF-8 input per side and 8 MiB of output; the engine has a 9-second computation budget and the page terminates its worker after 10 seconds including startup. Highly dissimilar inputs may hit the time limit. There is no synchronous main-thread fallback. Cancel comparison, input edits, Clear, tool switching and page navigation terminate pending work; late results are discarded. CRLF and LF are treated equally; blank lines and trailing newlines remain significant. Inputs are never uploaded.
- UTF-8 Base64 and URL component encoding/decoding. Binary Base64 that is not valid UTF-8 is rejected.
- SHA-256, SHA-384, SHA-512 and SHA-1 using Web Crypto, plus a self-hosted MD5 implementation from @noble/hashes, with optional expected-hash comparison. Files are read into memory, bounded to 100 MiB. Requires HTTPS or localhost. SHA-1 and MD5 are provided for legacy checksum comparisons; SHA-256 or stronger is recommended. MD5 is processed in 1 MiB batches with a yield between batches. No file data leaves the browser.
- Timestamp conversion at `/#timestamp`: explicitly select Unix seconds (up to three fractional digits), integer milliseconds, ISO 8601 with `Z`/offset, UTC calendar time, or local calendar time. Outputs Unix seconds/milliseconds, UTC ISO, local time with offset and the browser's IANA zone. Invalid dates, local DST gaps and repeated wall times are rejected; use an explicit ISO offset to resolve ambiguity. Use current time reads the device clock. Calendar input is `YYYY-MM-DD HH:mm[:ss[.SSS]]`; ISO input uses `T` and a zone. Device time-zone rules come from the browser, with no server lookup.
- Text cleanup at `/#cleanup`: trim lines/trailing whitespace, remove blank lines, deduplicate (exact or Unicode lowercase comparison), natural A–Z/Z–A sorting (English collation, case-insensitive), collapse spaces/tabs, uppercase/lowercase, and normalize line endings to LF. Keeps first occurrences and preserves a final newline when a line operation leaves any lines. A terminating newline is not sorted as an extra blank line. Up to 1 MiB of UTF-8 input. Reveal shows whitespace and Unicode control/format/separator characters as labeled markers, retaining visible line breaks. It inspects the original line endings instead of normalizing them. Use result as input lets users chain operations explicitly; collapsing spaces/tabs intentionally changes indentation.

## File comparison

Choose **Open files** under Diff Checker for UTF-8 files up to **50 MiB each**. A leading UTF-8 BOM is accepted and ignored for comparison; malformed UTF-8 and apparent binary data are rejected. Files are read in 1 MiB chunks inside a dedicated worker, with read progress followed by an indeterminate comparison stage. The page terminates comparison work after 60 seconds; the worker's own budget is 55 seconds. Very dissimilar files may hit that limit.

This mode keeps decoded lines and compact diff segments in worker memory rather than constructing a giant result string or copying inputs into textareas. Memory still grows with file size and line count: this is not constant-memory or disk-backed comparison. A **1,000,000-line guard per file** prevents pathological inputs from consuming excessive indexing memory. Desktop browsers are recommended; availability depends on device memory.

The viewer opens at the first change and renders at most 60 rows at a time. It uses 10,000-row pages to avoid browser maximum-scroll-height limits, with previous/next-page and go-to-row controls. Source line numbers and added/removed colors are shown. Previews shorten lines after 4,000 UTF-16 code units (without splitting surrogate pairs); full text remains in the worker and is included in Download full comparison. CRLF is normalized to LF; lone CR characters remain data and are labeled in previews. A final newline remains significant. This is a line comparison, not a byte-integrity check.

Full downloads are assembled from bounded chunks as a Blob in the worker, with a 25-second assembly budget and 30-second page-side operation deadline. No result is uploaded or written to an original file. The result worker is retained for browsing/export until Clear, an input/mode change, a new comparison, tool switching or page navigation; those actions terminate it and reject stale pending requests.

Input is cleared when switching tools or using Clear. No tool reads the clipboard or executes entered content. Existing toolkit links serve shell scripts and remain separate from the browser utilities.

## Browser library builds

The `vendor/diff.mjs`, `vendor/md5.mjs` and `vendor/yaml.mjs` bundles and their license notices are committed. Maintain the entry points in `src/` and the exact versions in `package.json`/`package-lock.json`; rebuild with:

```sh
npm ci --prefix browser
npm run build --prefix browser
```

CI rebuilds the bundle and removes `browser/node_modules` before creating the Pages artifact. There is no runtime CDN. The same-origin worker is allowed explicitly in the homepage CSP; network connections remain blocked.

## Validation

CI runs the transformation tests with Node.js 22+:

```sh
node --test tests/Test-BrowserTools.mjs tests/Test-BrowserDiff.mjs tests/Test-BrowserFileDiff.mjs tests/Test-Subnet.mjs
```

Serve the repository over HTTP for local browser testing (ES modules do not load reliably via `file://`):

```sh
python3 -m http.server 8765 --bind 127.0.0.1
```

Optional end-to-end checks require Playwright installed in the development environment and Chromium. Run against that server:

```sh
BROWSER_TEST_URL=http://127.0.0.1:8765 CHROMIUM_PATH=/usr/bin/chromium node tests/Test-BrowserUI.cjs
```

The checks exercise all eight utilities, errors, hashing/matching, input clearing, mobile width and absence of external page requests. Screenshots are saved under `/tmp`. They do not publish or deploy the site.

Worker lifecycle/responsiveness checks use synthetic input, a real processing timeout and worker termination (about 10 seconds):

```sh
BROWSER_TEST_URL=http://127.0.0.1:8765 CHROMIUM_PATH=/usr/bin/chromium node tests/Test-BrowserDiffUI.cjs
```

The diff suite also checks reconstruction and minimal edit counts against a small reference implementation, large sparse changes, byte limits, cancellation/restart, worker failures and unsupported browsers.

The file suite includes real 50 MiB synthetic file comparisons, chunk-boundary/UTF-8 tests, format consistency, preview truncation and persistent-worker lifecycle checks. An optional Chromium test creates two temporary 50 MiB files, checks responsiveness, distant-row navigation, bounded DOM, full download and cancellation, then deletes the fixtures:

```sh
BROWSER_TEST_URL=http://127.0.0.1:8765 CHROMIUM_PATH=/usr/bin/chromium node tests/Test-BrowserFileDiffUI.cjs
```

## Local file viewers

The homepage also links to `/viewer/#evtx`, `/viewer/#logs` and `/viewer/#csv`. These standalone viewers use our own JavaScript EVTX and CSV readers and run entirely on the device, with explicit opt-in offline support. See [viewer help](../viewer/README.md) for parsing coverage, limits and tests.

The local [EML analyser](../eml/README.md) at `/eml/` reads email headers, MIME bodies, routing, inert URLs and attachment hashes using our own JavaScript MIME parser.

The [XML formatter and file inspector](../inspect/README.md) at `/inspect/#xml` and `/inspect/#file` add XML structure navigation and signature / Windows PE metadata analysis. They use native XML parsing, self-hosted libmagic 5.48 (WASMagic 1.0.12 with its full default database) for identification, and our bounded binary reader for detailed PE analysis. The engine is loaded only on explicit file inspection; see the linked help for browser coverage and fallback limits.

The [local investigation tools](../forensics/README.md) at `/forensics/#har`, `/forensics/#lnk` and `/forensics/#binary` analyse HAR captures, shortcut metadata and binary strings/image boundaries in disposable workers. No external dependencies or input persistence.

The [SQLite viewer](../sqlite/README.md) at `/sqlite/` uses self-hosted official SQLite WebAssembly for an in-memory read-only snapshot, optional WAL recovery, browsing, SQL, exports and BLOB inspection. The engine is loaded only on explicit open and is copied by the browser library build.

## Browser Workbench deployment version

The standalone [browser file transfer](../transfer/README.md) at `/transfer/` is homepage slot 1 and explicitly uses WebRTC to send an approved file to another browser. Manual pairing requires no signalling server. Public STUN defaults on and can be disabled; no TURN/file relay is configured. Supported desktop Chrome/Edge receives directly to a selected destination; modern Firefox uses quota-bound browser temporary files followed by an explicit download. Active-file leases and scoped cleanup protect other tabs. Unsupported storage contexts retain a 100 MiB memory fallback. The page has its own networking/storage disclosures and does not change other tools' policies.

The homepage shows its version beside BROWSER WORKBENCH, including on mobile. `version.json` holds the base semantic version. The site workflow runs `node browser/stamp-version.mjs` to stamp `v1.0.0+build.<GitHub run number>` into the deployed HTML as a plain-text badge, without a source or commit link. Each deployment has a distinct build identifier without manually editing the page. Local/source checkouts show `-dev`; no runtime metadata request or JavaScript is needed to display the label. Update the base version deliberately for a named release. CLI toolkit versions are independent.
