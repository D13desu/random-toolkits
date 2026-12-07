# Local EML analyser and parser

Open `/eml/` and select **Analyse locally** after choosing or dropping a saved `.eml` message. The independent RFC 5322/MIME reader is implemented in `parser.mjs`; there is no runtime parser package, CDN or server API. Parsing and hashes run in a disposable Web Worker. Message data is never uploaded, saved in browser storage, or cached.

## What it shows

- Message identity: decoded subject, From/To/Cc/Reply-To/Return-Path, original Date and explicitly zoned UTC date, Message-ID, original byte size and SHA-256.
- Repeated and folded headers, with decoded RFC 2047 B/Q encoded-words and the original header block. Header filtering retains duplicates and source order.
- Received routing chain, oldest first, with observed hosts/IP addresses, reported times and inter-hop differences. Headers and server clocks can be forged or incorrect; the first hop is not automatically a trusted origin.
- Authentication-Results, ARC-Authentication-Results and Received-SPF as **reported claims**, with the declaring server and raw header retained. DKIM signature domain/selector/algorithm metadata is displayed. The tool does not trust a header merely because it says pass, verify cryptographic signatures, retrieve DNS keys, or independently validate SPF/DKIM/DMARC/ARC. Comments containing apparent results are not interpreted as real method results.
- MIME structure, readable plain-text bodies, text extracted from HTML and an HTML-source-as-text view. HTML is never inserted as HTML or placed in an iframe. Images, scripts, styles, forms, embedded content and remote URLs are never loaded or executed. Text extraction is best effort rather than a complete HTML renderer.
- Inert URL references from common HTML attributes, readable text and selected list/content-location headers, including destination hosts, user-information, punycode hosts and factual displayed-URL host differences. No links are opened. Extraction is not exhaustive: CSS, JavaScript and all possible HTML obfuscations are not emulated. Relative links do not acquire an assumed base URL.
- Attachment and inline-resource metadata, decoded byte sizes and SHA-256 hashes. Explicit Download copy extracts the decoded bytes as a download; nothing is previewed or executed. Malformed/unsupported transfers have no decoded hash or extraction. Filenames are sanitized only for saving; the report retains their interpreted names.

JSON analysis export includes metadata, decoded headers, body/source previews, parser observations and attachment hashes, not attachment payloads. Download original .eml retains the exact source bytes. Header/table filtering and body selection do not alter the exported report.

Format references: [RFC 5322](https://www.rfc-editor.org/rfc/rfc5322), [RFC 2045/2046](https://www.rfc-editor.org/rfc/rfc2045), [RFC 2047](https://www.rfc-editor.org/rfc/rfc2047) and [RFC 2231](https://www.rfc-editor.org/rfc/rfc2231).

## Supported MIME features

CRLF/LF/CR header lines; folded and duplicate fields; quoted parameters; RFC 2047 encoded words; RFC 2231 extended/continued filenames; common TextDecoder charsets; 7bit/8bit/binary, strict base64 and quoted-printable; nested multipart/mixed, alternative and related; inline resources and opaque attachments. Adjacent encoded-words and encoded display names with punctuation are handled without changing mailbox boundaries. Missing base64 padding is tolerated with an observation.

Bodies without a declared charset are attempted as UTF-8. Invalid unencoded UTF-8 header bytes use a reported Windows-1252 display fallback. Invalid text, unknown charsets, malformed transfers, missing multipart closing boundaries and duplicate singleton fields are reported rather than silently ignored. Duplicate MIME parameters and singleton headers use the first occurrence. Outlook `.msg` compound files are supported as described below. Attached messages can be inspected in a separate context and navigated back to their parent. Multipart digests are not expanded. S/MIME/PGP content is retained but not decrypted or signature-verified.

Review cues describe observable identity/URL differences. They do not classify a message as safe or malicious; legitimate mailing platforms commonly use different From, Reply-To and Return-Path domains.

## Evidence-led investigation

The summary now separates **outer-message identity/authentication** from **unverified inline forwarded claims**. Bounded English/Spanish Gmail/Outlook-style forward markers and From/De, Date/Fecha/Sent/Enviado, Subject/Asunto and To/Para labels are recognised in decoded readable bodies. Matching plain-text/HTML alternatives become one quoted block with separate source references. A subject such as Fwd alone is only a hint. These are body claims, not reconstructed original RFC 5322 headers: available SPF/DKIM/DMARC/ARC reports and Received routing cannot authenticate the original message in an inline quote. For that, obtain the original saved EML. Attached message/rfc822 files open in their own analysis context.

Display-name inspection checks outer From/Reply-To names and quoted senders for mixed Latin/Cyrillic/Greek letters and format controls. Confusable characters are highlighted with Unicode codes and script names; an explicitly labelled Latin-lookalike preview uses a small known-character mapping. This is not exhaustive UTS #39 homograph detection, brand verification or a phishing verdict. Ordinary accented Latin names are not flagged just for being non-ASCII; multilingual identities can be legitimate.

The summary presents **displayed URL → actual HTML destination** comparisons, including both portal/password-reset labels when they share one target. Sender domains are compared with displayed website hosts using literal DNS boundaries. No public-suffix/registrable-domain, ownership, reputation or brand assertion is made; legitimate providers commonly use different domains.

The Links view groups repeated values **by reference kind and destination**, keeping text mentions/plain-text alternatives separate from HTML destinations, resources and header references. Different labels and source MIME parts are retained. The default shows HTML/header/resource references; text-only messages fall back to text references. Plain-text mail clients may auto-link those mentions. URL path case is preserved when deduplicating. Copy URL retains the observed raw URL, so use the defanged export when sharing indicators.

Findings have buttons to open the supporting MIME body/HTML source or exact header. Body evidence includes its part ID and readable line when available; the quoted context is shown as inert text. Header IDs are stable within the parsed message. Routing IP extraction is restricted to connecting `from` clauses and validated literal addresses; dotted queue IDs/dates and by-only hosts are not promoted to sender IPs. Routing remains unverified outer-message evidence, not attribution of the original sender.

**Copy investigation summary** produces a defanged text report with source hash, outer identity/date, reported authentication scope, quoted senders, findings and evidence locations. **Export defanged indicators** produces deduplicated observed URLs, domains, sender/mailto addresses, reported routing IPs and message/attachment hashes, retaining roles and evidence references. Values use hxxp(s), [.] and [@] (IPv6 colons are bracketed); raw quotes/URLs are not included in that indicator export. These are not malicious-only blocking lists—text mentions, forwarding infrastructure and legitimate destinations are explicitly labelled. Full analysis JSON continues to retain original values and structured findings.

Enrichment retains 20 distinct forward blocks with 20 source references each, inspects the first 200 sender identities, and keeps up to 100 Unicode-name cues/findings and 2,500 indicators. Summary copying includes the first 50 findings with bounded descriptions. Retention-limit observations flag incomplete enrichment. Existing MIME/body/reference limits still apply. All enrichment remains local; no links, DNS records, reputation systems or tracking services are contacted.

## Bounds and lifecycle

One message up to 25 MiB. Up to 200 MIME parts / 20 nesting levels, 256 KiB / 2,000 fields per header block, and a 100 MiB cumulative MIME processing budget. Body analysis is limited to 2 MiB per body and 8 MiB across bodies. Content previews show up to 200,000 characters per body representation; original source preview shows up to 256 KiB. Up to 1,000 extracted references; tables preview up to 200 filtered headers/links, with bounded long-cell previews. Observations and view-specific notes identify analysis/preview limits and malformed content. The original source download remains complete.

Clear, Cancel and leaving the page terminate the worker and remove message content from the DOM. Parsing has a 60-second deadline; download/report operations have 20 seconds. Original files are never modified. The browser may retain ordinary downloaded copies only when the user explicitly requests them.

## Optional offline preparation

Prepare for offline use installs a Service Worker scoped to `/eml/`. Its explicit allowlist caches application HTML/JavaScript/CSS/help only. Email, headers, filenames, attachments and results are never cached. Prepare while online, then bookmark the analyser. Other toolkit routes are outside this offline scope. HTTPS or localhost and Service Workers are required.

## Validation

`node --test tests/Test-Eml.mjs tests/Test-EmlInvestigation.mjs` exercises synthetic RFC/MIME messages, decoded metadata and exact attachment/source hashes, multipart boundaries, encodings and international filenames, untrusted authentication reports, routing, dates, inert HTML, extraction bounds and malformed content.

With the repository served locally and Playwright/Chromium installed, run `node tests/Test-EmlUI.cjs`. This checks the actual worker/UI, HTML/resource isolation, header/link filtering, body views, byte-exact attachment/original/report downloads, copying, clearing/cancellation, mobile layout and offline reopening. Fixtures use synthetic data and reserved example domains, never client email.


`node tests/Test-EmlInvestigationUI.cjs` exercises forward/auth scope, Unicode highlights, comparisons, exact evidence navigation, reference categories, corrected routing IPs, defanged copy/downloads, clearing and mobile layouts against synthetic reserved-domain fixtures. The client's original message and its identifiers are not committed as test data.

## Outlook MSG

Our bounded MS-CFB/MS-OXMSG reader decodes Unicode/ANSI MAPI properties, recipients, plain text, inert HTML, compressed RTF, by-value attachments and embedded-message storages. Preserved internet headers feed the existing authentication/routing checks. Missing headers remain unavailable; MAPI properties are explicitly identified and never treated as authentication evidence. Embedded storage messages have no invented standalone file or hash: their parent container hash and storage path identify the evidence. Exact original files and decoded attachment bytes remain downloadable. Linked attachments are not fetched.

Limits: 25 MiB input, 10,000 directory entries, 100 MiB compound read budget, 200 attachments per message, five nested message contexts. RTF decoding is a passive best-effort text view (Windows-1252/Unicode); objects, formatting and encapsulated HTML are not rendered. Encrypted/protected messages are not decrypted. All parsing runs locally in the worker; message content never becomes active HTML.
