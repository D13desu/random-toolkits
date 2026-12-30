# Browser file transfer

`/transfer/` is a static, browser-to-browser file sender. It runs on GitHub Pages without a signalling server, account, runtime library, API token or backend. The browser initiating the invitation is a peer, not an HTTP server.

## Pair and transfer

1. The sender opens the page and selects **Create invite link**. Share the link privately with the intended receiver. Keep this tab open.
2. The receiver opens the link, selects **Create reply code**, and returns that code to the sender through a trusted channel.
3. The sender pastes the reply and selects **Connect to receiver**.
4. Compare the **entire pairing check** through a trusted channel (for example a phone call), then confirm it in both browsers. Stop if it differs.
5. The sender chooses a file and selects **Offer file**. The receiver reviews its name/size and explicitly accepts it.
6. After receipt, the receiver selects **Save received file**. The sender's acknowledgement means all declared bytes reached the receiving browser; it does not prove a disk save.

Only the sender can offer files in a session. Multiple files can be sent sequentially, with separate receiver approval. To reverse roles, disconnect and create another invite. No directory transfer, resume, multi-peer rooms or automatic file opening.

## Network and privacy

- HTTPS or localhost and WebRTC data channels/Web Crypto are required. GitHub Pages serves only the application assets. File bytes travel over the peer-to-peer WebRTC DTLS/SCTP data channel, using the browser's encryption/integrity implementation. No custom encryption protocol is used.
- Manual offer/answer exchange replaces server signalling. The invite is deliberately long because it contains the whole session description, including gathered ICE candidates; a short unique ID alone cannot pair browsers without some signalling transport. Messengers can truncate links: copy plain text if necessary. Invites expire after ten minutes; device clocks must agree approximately.
- The invite uses a URL **fragment**, which is not included in the HTTP request or Referer. The page removes that fragment from its address/history entry immediately and does not create a peer until an explicit action. This does not erase messenger logs, clipboard history, browser extensions or any previously copied link. Reply codes are manually shared, never sent to the site.
- Codes contain connection credentials, certificate fingerprints and candidates that may include local/public IP addresses. Treat them as private, temporary connection details. Your peer can learn your address. This is not an anonymity tool.
- With the public STUN checkbox off, there are **no configured discovery or relay servers**. This mode is intended for mutually reachable local networks. Browser mDNS, local-network policy, AP isolation and firewalls can prevent a connection even on the same LAN.
- Public STUN is **off by default**. When explicitly enabled by both parties, the browser contacts `stun:stun.l.google.com:19302` to discover its public address. This exposes network metadata to that service; file bytes are not sent through STUN. A receiver must explicitly match the invite's STUN preference before answering.
- There is **no TURN relay**, so some NAT/firewall combinations, VPNs and corporate networks will not work, even with STUN. The UI times out rather than promising universal connectivity. No automatic fallback to a file-upload service.
- Encryption does not authenticate a person's identity. The pairing check binds the session ID and both WebRTC certificate fingerprints using standard Web Crypto SHA-256. Compare the full value through a trusted channel to detect a substituted connection. Sharing and confirming codes through an already compromised channel cannot establish the intended person's identity by itself.
- There is no analytics, persistence, service worker, automatic upload, clipboard read or remote content embedded in this page. Its CSP blocks fetch/WebSocket connections. **WebRTC networking is separate from CSP `connect-src`** and is deliberately used here; do not describe the transfer page as an offline/no-network utility. The homepage's other local tools retain their own restrictions.

## Bounds and lifecycle

- One offered/active file per session, up to **100 MiB**. The receiver keeps bounded chunks in JavaScript memory and creates a Blob only on complete receipt. Blob creation/download may require additional memory; use smaller files on mobile. No disk streaming or resumable downloads in this version.
- Reliable, ordered data channel; **16 KiB** file chunks, approximately **256 KiB** send-queue high-water threshold plus one chunk, and **64 KiB** low-water threshold. The sender reads file slices rather than loading the entire source file. Native browser/WebRTC buffers and pending OS file I/O are additional to these application bounds.
- Receiver accepts only the declared length, matching transfer ID and correct protocol sequence. Unaccepted, oversized, repeated or out-of-order data closes the connection and discards partial data. No preview or execution of file content. Download filenames have path components/control and bidirectional override characters removed and reserved Windows names replaced.
- Candidate gathering is bounded to 15 seconds. Invites/pairing expire after ten minutes; after the sender applies the reply, connection establishment is bounded to 60 seconds. Five minutes without transfer activity, or a send queue stalled for 30 seconds, closes the connection. There is no short total transfer-duration limit while chunks continue to move.
- Cancel, connection interruption and page exit close the owned peer connection and release partial chunks. No reconnection/resume. A fully received file remains saveable after peer disconnection until Clear, the next acceptance or page exit. Clear and exit revoke any created object URL. JavaScript/OS memory erasure cannot be guaranteed.
- Closing/backgrounding either browser, device sleep and mobile browser suspension can interrupt transfers. Saving uses the browser download mechanism; it does not overwrite a chosen original via a filesystem API. Received files remain untrusted and are not malware-scanned by this tool.

## Maintenance and validation

`protocol.mjs` owns version-1 signal validation, fingerprint/check formatting, names and control-message validation. `peer.mjs` owns the WebRTC connection, protocol state, chunk flow control, approval, completion acknowledgement and cleanup. `app.mjs` handles the interface, lifecycle and explicit downloads. No bundling or endpoint assembler is required; Pages copies these files as part of the site. Browser Workbench's normal deployment build badge tracks site releases; CLI toolkit versions are unchanged.

Pure/synthetic protocol tests:

```sh
node --test tests/Test-Transfer.mjs
```

Real two-context Chromium integration (requires development-only Playwright and Chromium):

```sh
CHROMIUM_PATH=/usr/bin/chromium node tests/Test-TransferUI.cjs
```

The dedicated `browser-transfer` CI job installs pinned development-only Playwright 1.62.1 in the runner's temporary directory and runs both suites with its Chromium. No test dependencies enter the production artifact. The browser suite uses synthetic disposable files and a local HTTP server. It checks manual pairing, matching checks, bilateral confirmation, explicit acceptance, chunked byte-for-byte output, sequential/empty files, decline, mid-transfer cancellation, cleanup, mobile layout and absence of signalling fragments in HTTP requests. It does not validate different physical devices, mobile browser suspension or real cross-network NAT/STUN reachability. No real user files are test fixtures. A managed browser policy that disables direct WebRTC can prevent testing; use a separate development test browser rather than modifying policy.
