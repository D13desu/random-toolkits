# Local browser tools

The root `index.html` is the GitHub Pages homepage. `style.css` supplies the responsive layout; `app.mjs` handles the interface; `tools.mjs` contains pure transformations. No bundler, package install, remote assets, analytics, network API or input storage is required in production. The page's content security policy blocks network connections and permits same-origin scripts and styles only. Clipboard writes require an explicit Copy action; clipboard reads are never requested.

Utilities:

- JSON formatting/minification. Invalid JSON and numbers outside JavaScript's safe integer/finite range are rejected to avoid silently changing large numeric identifiers; represent those IDs as strings.
- Line comparison using longest common subsequence, bounded to 1,000 lines per side. CRLF and LF are treated equally; blank lines and trailing newlines remain significant.
- UTF-8 Base64 and URL component encoding/decoding. Binary Base64 that is not valid UTF-8 is rejected.
- SHA-256, SHA-384 and SHA-512 using Web Crypto, with optional expected-hash comparison. Files are read into memory, bounded to 100 MiB. Requires HTTPS or localhost. No file data leaves the browser.
- IPv4 CIDR calculation including /0, /31 point-to-point and /32 host boundaries. IPv6 is outside this version's scope.

Input is cleared when switching tools or using Clear. No tool reads the clipboard or executes entered content. Existing toolkit links serve shell scripts and remain separate from the browser utilities.

## Validation

CI runs the transformation tests with Node.js 22+:

```sh
node --test tests/Test-BrowserTools.mjs
```

Serve the repository over HTTP for local browser testing (ES modules do not load reliably via `file://`):

```sh
python3 -m http.server 8765 --bind 127.0.0.1
```

Optional end-to-end checks require Playwright installed in the development environment and Chromium. Run against that server:

```sh
BROWSER_TEST_URL=http://127.0.0.1:8765 CHROMIUM_PATH=/usr/bin/chromium node tests/Test-BrowserUI.cjs
```

The checks exercise all five tools, errors, hashing/matching, input clearing, mobile width and absence of external page requests. Screenshots are saved under `/tmp`. They do not publish or deploy the site.
