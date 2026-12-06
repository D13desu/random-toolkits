# Local investigation tools

Open `/forensics/#har`, `/forensics/#lnk` or `/forensics/#binary`. All analysis uses our own JavaScript readers in a disposable worker. Files are not uploaded or persisted. URLs, paths, scripts, response bodies and extracted files are never opened, resolved or executed. There are no external libraries, tracking services or remote lookups. A restrictive CSP blocks embedded content.

Every analysis includes the source filename, exact byte size and SHA-256 of all original bytes. Clear, navigation and cancellation terminate the worker and discard the analysis. A 45-second watchdog stops stalled parsing or hashing. This is format inspection, not a malware verdict or forensic authenticity check. Parser observations and partial/preview limits are shown explicitly. Application assets must load from the site before use.

## HAR analyser

- UTF-8 HAR JSON up to **50 MiB / 50,000 requests**. Requires `log.entries`; malformed individual entries are skipped with a count. Source ordering is retained in entry IDs; the default timeline sorts by reported start time.
- Filter loaded requests by literal text, HTTP errors/status zero, redirects or sensitive-field presence. Sort by timeline, duration or status. Tables show 200 rows per page; Up/Down moves selection across pages. URLs and redirect targets are inert text.
- Summary includes recorded request count, HTTP errors/status zero, redirects, sensitive requests and known transfer bytes. Transfer uses `_transferSize`, or nonnegative response body + header bytes when both are known. Unknown is not treated as measured zero. These are capture-reported figures, not a live network test.
- The waterfall positions requests using reported timestamps and durations. Details show blocked, DNS, connect, SSL, send, wait and receive times. SSL is already included in connect and is not added twice. Missing/negative timings are unavailable. A missing total falls back to the sum of known phases, explicitly labelled as potentially partial; no known phases leaves duration unknown. Invalid start times have no timeline position. Redirect destinations are listed; chains are not inferred across unrelated requests.
- Headers, query parameters, cookie presence and request-body previews are available. Response bodies are deliberately omitted. Header/cookie/query/form lists are capped at 1,000 per side, individual strings generally at 16 KiB, URLs at 32 KiB and request-body text at 64 KiB. Previews may be partial; the original HAR remains unchanged.
- Common authorization/cookie/token/password/key/session fields, URL credentials/fragments and request bodies are hidden by default. **Show sensitive HAR values** reveals them locally and includes them in JSON exports. This is a convenience mask, not a comprehensive sanitiser: arbitrary headers, URL paths, custom fields and filenames may still contain sensitive information. Review reports before sharing them.
- Export JSON contains all retained requests, not only the active filter. Hidden-value mode applies to both copied details and exports. The export records whether sensitive values were included. Source SHA-256 always describes the original, unredacted input.

## LNK analyser

Windows Shell Link files up to **2 MiB**. Validates the 0x4C header and Shell Link CLSID, bounds-checks offsets and decodes:

- Header flags, target-file attributes/size, icon index, display command and hotkey; creation/access/write FILETIMEs, labelled as **stored target timestamps**, not shortcut creation timestamps.
- LinkInfo local base paths, path suffixes, volume type/label/serial, network share and mapped device fields, including Unicode variants.
- StringData description, relative path, working directory, arguments and icon location (Unicode or Windows-1252 assumption for ANSI).
- Environment target/icon strings, tracker machine ID/raw tracker IDs and KnownFolder metadata. Other ExtraData blocks are listed by signature and size.

Shell namespace IDLists are counted and bounded, not resolved. Environment variables, relative paths and known-folder IDs are not resolved on this browser's machine. No target is opened or tested. ExtraData is limited to 256 blocks and null-terminated strings to 64 KiB. Unsupported block contents remain uninterpreted; malformed/truncated structures produce errors rather than guessed targets. Missing terminators/trailing bytes are observations. Stored metadata may be forged.

## Binary strings and carving

Inputs up to **100 MiB**. Minimum string length: 4–256 characters (default 4). Scans ASCII and printable Latin-1 UTF-16LE/BE runs at both byte alignments. Other Unicode scripts are not decoded by this initial reader. Offsets and byte lengths refer to the original input; shifted contained wide-string aliases are suppressed. This finds possible readable runs, not necessarily intentional strings.

Filter all strings, URL-like strings, or Windows/UNC/common Unix path-like strings. Display is paginated at 200 rows. A result preview is limited to 4,096 characters, with at most 50,000 runs and 4 MiB of retained preview text. Limits are reported. Export filtered strings as text, copy selected details or export the whole analysis as JSON. Very long runs retain their original byte length and a truncation flag.

Carving separately scans signatures:

| Format | Extraction conditions |
| --- | --- |
| PNG | IHDR dimensions/parameters, bounded chunks, CRCs, nonempty IDAT and IEND boundaries checked. |
| GIF | Header/dimensions, colour tables, image/extension sub-blocks, nonempty image data and trailer boundaries checked. |
| JPEG | Frame/scan segment lengths, entropy marker escaping/restarts and EOI boundaries checked. |
| PDF, ZIP, MZ/possible PE | Signature candidate only. No end boundary validation or extraction. |

**Validated boundaries do not mean a fully decoded, trustworthy or safe image.** Compressed pixels, LZW streams and JPEG coding tables/entropy are not decoded or fully validated. Files may overlap; signatures can occur by chance. Carving includes standalone files at offset zero as well as embedded files. No fragmented-file recovery, decompression or filesystem reconstruction is performed.

Limits: 1,000 signature hits, 500 image-validation attempts, 200 MiB cumulative validation byte budget, 20,000 PNG chunks/GIF blocks per candidate, 100,000 JPEG markers per candidate. Later hits remain candidates or are omitted with an observation when limits are reached. Details include up to 288 nearby bytes as hex. Download is enabled only for validated image spans and copies those exact original bytes to an inert `application/octet-stream` download; nothing is previewed automatically.

## Maintenance and checks

No build step or runtime dependencies are required. The site workflow runs `node --test tests/Test-Forensics.mjs`. Synthetic fixtures cover HAR timings/redaction, ANSI/Unicode/local/UNC Shell Links, malformed offsets, string offsets, image boundaries/CRCs and byte-exact spans.

Serve the repository on port 8765 and run `node tests/Test-ForensicsUI.cjs` with Playwright/Chromium available; `BROWSER_TEST_URL` overrides the origin. Browser checks cover workers, filters, timeline/keyboard pagination, default masking and reveal/export, inert targets/URLs, exact carved downloads, errors, mobile layout, clear/cancel/watchdog, and no external requests or storage. Fixtures are generated examples, not client captures.
