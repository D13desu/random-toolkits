# XML formatter and file inspector

Both tools run locally at `/inspect/`. No file uploads, external lookups, execution or evidence persistence. Clear releases the current analysis; refresh discards it. Application files must load from the site before use.

## XML

Open a file or paste up to 2 MiB. UTF-8 and BOM-marked UTF-16 are supported; file loading also honours XML encoding declarations supported by the browser. Output is UTF-8, with two- or four-space indentation. Mixed content, CDATA, attributes, namespaces and inherited `xml:space` are preserved. Formatting element-only content replaces indentation whitespace; this is not canonical XML and invalidates existing XML signatures.

Native browser XML parsing checks well-formedness. DTDs and entity declarations are rejected. Tree text is rendered inertly; stylesheet instructions, scripts, SVG and external references are never applied or loaded. Maximum 20,000 elements, 40,000 total DOM nodes, 128 levels and 8 MiB formatted output. Search finds node names, values and paths and retains ancestors. Expand/collapse branches; arrow keys navigate the tree, with 200 visible rows per page. Node previews are limited to 64 KiB.

## File type and PE inspection

Up to 100 MiB, parsed in a disposable worker, with SHA-256 of all original bytes. Recognises common document, image, archive, database, event-log and executable signatures. Identification is not complete format validation. Extension comparisons cover format families; an agreement is not a safety verdict. Text and ZIP subtype detection are labelled heuristics or container markers. ZIP contents are not decompressed; ZIP64 and multi-disk subtype detection are unsupported. OLE/CFB does not distinguish MSG from older Office documents or MSI files.

PE32 and PE32+ metadata includes architecture, entry point, image base, subsystem, characteristics, section ranges/access and sampled entropy, imports, delay imports, exports, resource directory, version strings, small manifests and embedded certificate-table metadata. Manifest text is never rendered as HTML/XML. Missing or malformed structures produce observations; already parsed metadata may be partial. Resources are listed, not extracted or executed. Binary strings use a bounded printable ASCII representation.

Limits: 96 sections, 512 import descriptors per directory, 4,096 aggregate import symbols, 4,096 exports, 1,024 resource payloads, resource depth 8, 128 certificate entries. Entropy samples the first 256 KiB per section, not necessarily the whole section. Version resources are inspected up to 1 MiB and manifests up to 64 KiB, with a combined 4 MiB resource preview budget. ZIP subtype identification examines at most 10,000 directory entries / 2 MiB directory data.

An embedded certificate table is **not** a verified Authenticode signature. Cryptographic integrity, certificate trust, revocation and catalog signatures are not checked. File timestamps, metadata, import names and version strings are untrusted claims. No malware verdict or reputation check is provided. JSON reports contain the filename and parsed metadata; download them explicitly when required.

## Development checks

`node tests/Test-Inspector.mjs` exercises synthetic PE32/PE32+ headers, imports, delay imports, forwarded exports, version/manifest resources, certificate bounds, ZIP markers and malformed inputs. `node tests/Test-InspectorUI.cjs` uses Playwright with Chromium against a local server on port 8765 (`BROWSER_TEST_URL` overrides it) to verify native XML round trips, tree/navigation, decoding, worker reports, downloads, mobile layout and no external requests.
