# XML formatter and file inspector

Both tools run locally at `/inspect/`. No file uploads, external lookups, execution or evidence persistence. Clear releases the current analysis; refresh discards it. Application files must load from the site before use.

## XML

Open a file or paste up to 2 MiB. UTF-8 and BOM-marked UTF-16 are supported; file loading also honours XML encoding declarations supported by the browser. Output is UTF-8, with two- or four-space indentation. Mixed content, CDATA, attributes, namespaces and inherited `xml:space` are preserved. Formatting element-only content replaces indentation whitespace; this is not canonical XML and invalidates existing XML signatures.

Native browser XML parsing checks well-formedness. DTDs and entity declarations are rejected. Tree text is rendered inertly; stylesheet instructions, scripts, SVG and external references are never applied or loaded. Maximum 20,000 elements, 40,000 total DOM nodes, 128 levels and 8 MiB formatted output. Search finds node names, values and paths and retains ancestors. Expand/collapse branches; arrow keys navigate the tree, with 200 visible rows per page. Node previews are limited to 64 KiB.

## File type and PE inspection

Up to 100 MiB, parsed in a disposable worker, with SHA-256 of all original bytes. Identification uses **libmagic / file 5.48**, via pinned **WASMagic 1.0.12**, with its full bundled default compiled magic database. This brings the broad format coverage of the Unix `file` engine, including document, database, disk-image, archive, executable, media and text-format rules. Identification is a classification, not complete format validation or a safety verdict.

The self-hosted engine and database download only after **Inspect locally**, not when opening the homepage, XML tool or inspector. The assets total about 1.71 MiB before HTTP compression (about 52 KiB JavaScript plus 1.66 MiB WebAssembly). There are no CDN requests. A modern WebAssembly-capable browser is required. The CSP permits WebAssembly compilation without permitting JavaScript eval. Browser asset caching may avoid subsequent downloads; evidence is not cached or persisted.

All original file bytes are supplied to libmagic, subject to its own internal inspection limits. Browser buffer detection is not identical to every desktop `file` invocation: no filesystem, permissions, symlink, device or external-program checks; compressed contents are not decompressed. Compile-time features and future database updates also affect coverage. Unknown files can still be reported as generic data. The interface and JSON report show the engine version rather than claiming universal detection.

If the engine cannot load or initialise, a clearly labelled **basic built-in detector (fallback)** still supplies the original short signature list and PE metadata. The basic extension comparison covers only those known format families, and an agreement is not a safety verdict. Its ZIP subtype checks use directory markers without decompression (no ZIP64 or multi-disk subtype checks). Its OLE/CFB check alone does not distinguish MSG, older Office or MSI files, although libmagic can provide a more specific classification when the structure supports it.

Clear and Cancel terminate the worker and release its engine and file memory. A 45-second watchdog also terminates a stuck inspection, including download/initialisation, parsing and hashing. A timed-out inspection produces no report. JSON `format` is the primary classification; `identification` records engine, description, supplied byte count and scope, and `basicDetection` records the independent built-in result and extension-family comparison.

PE32 and PE32+ metadata includes architecture, entry point, image base, subsystem, characteristics, section ranges/access and sampled entropy, imports, delay imports, exports, resource directory, version strings, small manifests and embedded certificate-table metadata. Manifest text is never rendered as HTML/XML. Missing or malformed structures produce observations; already parsed metadata may be partial. Resources are listed, not extracted or executed. Binary strings use a bounded printable ASCII representation.

Limits: 96 sections, 512 import descriptors per directory, 4,096 aggregate import symbols, 4,096 exports, 1,024 resource payloads, resource depth 8, 128 certificate entries. Entropy samples the first 256 KiB per section, not necessarily the whole section. Version resources are inspected up to 1 MiB and manifests up to 64 KiB, with a combined 4 MiB resource preview budget. ZIP subtype identification examines at most 10,000 directory entries / 2 MiB directory data.

An embedded certificate table is **not** a verified Authenticode signature. Cryptographic integrity, certificate trust, revocation and catalog signatures are not checked. File timestamps, metadata, import names and version strings are untrusted claims. No malware verdict or reputation check is provided. JSON reports contain the filename and parsed metadata; download them explicitly when required.

## Development checks

`npm ci --prefix browser` and `npm run build --prefix browser` rebuild all self-hosted browser libraries, including libmagic. `node tests/Test-Libmagic.mjs` checks the real pinned database against generated RTF, Access, ISO, PostScript, JSON, XML, MP4, torrent and empty fixtures, plus adapter failures and the shipped WASM/notice files. `node tests/Test-LibmagicUI.cjs` exercises the bundled engine in Chromium, lazy loading, CSP, local-only requests, labelled download-failure fallback and timeout/cancellation.

`node tests/Test-Inspector.mjs` exercises synthetic PE32/PE32+ headers, imports, delay imports, forwarded exports, version/manifest resources, certificate bounds, ZIP markers and malformed inputs. `node tests/Test-InspectorUI.cjs` uses Playwright with Chromium against a local server on port 8765 (`BROWSER_TEST_URL` overrides it) to verify native XML round trips, tree/navigation, decoding, worker reports, downloads, mobile layout and no external requests.


## Engine provenance and updates

- WASMagic 1.0.12: <https://github.com/moshen/wasmagic/tree/0603216834f8026e341333f3c86c9eb5e06a9295> (BSD-2-Clause).
- Bundled libmagic / file 5.48 and default database: upstream submodule <https://github.com/file/file/tree/eb754ace19fed5481d8142426543100a2d6bae4e> (BSD-2-Clause).
- The package archive is pinned by version and integrity in `browser/package-lock.json`. `browser/build.mjs` bundles the browser loader, copies the unchanged upstream WASM and generates `vendor/LICENSE-libmagic.txt`. Node-only fs/crypto branches are excluded from execution in the browser build; no Node polyfills or remote imports are used.
- To update, review the upstream release/submodule and licenses, change the exact package pin and build guard, update the displayed version/provenance, rebuild, and rerun both parser and browser suites. Changing database rules can change classifications.
