# VPS signalling deployment

This is the toolkit's own small **Node.js 22+ HTTPS signalling service**, using only Node's built-in libraries. A reverse proxy terminates HTTPS; the Node process binds to loopback. Bounded HTTP long polling delivers answers without a WebSocket dependency. The static browser page stays on GitHub Pages.

The production hostname is **signal.d0xd.com**. **turn.d0xd.com** remains the separate coturn endpoint. A second hostname can use the same VPS and reverse proxy, but does not let two processes bind the same IP/port. These instructions prepare a deployment; they do not establish that DNS, certificates or the real VPS have been configured/tested.

The commands target a Linux VPS with systemd. Use a system Node installation readable by the service account outside protected home directories; an interactive user's NVM installation under `/root` or `/home` is not suitable for this unit without adapting its sandbox.

## Before installing

1. Point `signal.d0xd.com` A/AAAA records to the VPS; publish AAAA only if IPv6 actually works there.
2. Check listeners and Node. Keep coturn running:

   ```sh
   sudo ss -lntup
   node --version
   command -v node
   ```

   Node must be **22 or newer**. The unit below assumes `/usr/bin/node`; adjust `ExecStart` if your approved Node installation uses another absolute path.
3. Check who owns **80/443** and whether **8787** is free. If an existing HTTP reverse proxy owns 443, add a virtual host there. If coturn owns 443 on the same IP, use a second IP, or plan a different listener arrangement before installing this proxy. A new DNS name alone does not solve that conflict. Do not stop or relocate coturn blindly. Public HTTPS/ACME access and existing TURN/relay firewall ports remain operator-managed; no firewall commands are applied by this package.

## Install the service files

Run from the root of a reviewed checkout/copy containing these files **on your VPS**. For pre-merge setup, use the PR's head revision, rather than a production branch that does not contain the service yet:

```sh
sudo install -d -m 755 /opt/d0xd-signal/transfer/signalling
sudo install -m 644 transfer/protocol.mjs transfer/ice-config.mjs /opt/d0xd-signal/transfer/
sudo install -m 644 transfer/signalling/server.mjs /opt/d0xd-signal/transfer/signalling/
sudo install -m 644 transfer/signalling/d0xd-signal.service /etc/systemd/system/d0xd-signal.service
if ! sudo test -e /etc/d0xd-signal.env; then
  sudo install -m 600 transfer/signalling/.env.example /etc/d0xd-signal.env
fi
sudoedit /etc/d0xd-signal.env
```

On an upgrade, **preserve the existing `/etc/d0xd-signal.env`**, copy only the service/code updates, and use `sudo systemctl restart d0xd-signal`. Do not overwrite locally configured secrets with the example. There is no `npm install`, database, file spool, container or endpoint compilation.

By default, rooms can be created from the allowed website origin with strict resource/rate limits. Set a private `CREATE_KEY` if invite creation should be restricted. Senders enter it once per invite under **Invite creation key**; receivers only need the invite link. It is not embedded in the site or shared link. CORS is a browser boundary, not authentication: non-browser callers can forge Origin, so keys and relay-side quotas matter for public deployments.

## Optional automatic coturn credentials

Leave `TURN_SECRET` unset to use signalling without issuing relay credentials; manual TURN settings remain available in the browser. To issue short-lived credentials, configure coturn's established REST authentication (`use-auth-secret` and a private `static-auth-secret`) and put that **same private secret only in `/etc/d0xd-signal.env`** as `TURN_SECRET`. Set `TURN_URLS` to listeners your coturn actually exposes, including `turns:` only with working TLS/certificates. This service does not reconfigure coturn or assume REST mode is already enabled.

When `TURN_SECRET` is present, service startup requires either `CREATE_KEY` or explicit `ALLOW_PUBLIC_TURN=true`. The latter deliberately permits public credential issuance; configure coturn's own allocation quotas, bandwidth limits and abuse monitoring before selecting it. HTTP rate limits alone do not bound relay traffic or keep credentials from being reused until expiry. The secret never goes to browsers. Issued credentials are generated separately for the owner and the one receiver, using the coturn REST username/password convention with Node's standard HMAC library.

`TURN_TTL_SECONDS` defaults to **3600**, configurable from 600 to 86400. Choose a lifetime appropriate for large transfers and the actual coturn allocation/refresh behaviour; automatic renewal is not implemented. Browser credentials remain in session memory and clear from form fields. Rooms last only ten minutes; deleting a room does not revoke already-issued TURN credentials. Rotate the coturn secret using your existing operational procedure if necessary.

Start and inspect the loopback service:

```sh
sudo systemctl daemon-reload
sudo systemctl enable --now d0xd-signal
sudo systemctl status d0xd-signal --no-pager
curl --fail --max-time 10 http://127.0.0.1:8787/health
```

The health response is `{"ok":true}`. Startup failures report configuration problems, including missing protection for TURN issuance. `journalctl -u d0xd-signal` contains startup/process messages; the application does not log room capabilities, SDP, request bodies or issued credentials. Avoid enabling reverse-proxy debug/body/header logging that would expose them. Keep the environment file root-owned and mode 600, outside the web root and repository.

## HTTPS reverse proxy

If Caddy is your existing/selected proxy, append `Caddyfile.example` to its configuration and keep other sites intact. It obtains/renews the certificate using your normal ACME reachability. With Caddy installed through your normal package-management process:

```sh
sudoedit /etc/caddy/Caddyfile
sudo caddy validate --config /etc/caddy/Caddyfile
sudo systemctl reload caddy
curl --fail --max-time 20 https://signal.d0xd.com/health
```

For another proxy, forward this hostname to `http://127.0.0.1:8787`, allow POST/PUT/GET/DELETE/OPTIONS, cap request bodies at 128 KiB, and allow at least 25 seconds for long-poll responses. Overwrite **X-Real-IP** with the actual client IP before forwarding. `TRUST_PROXY=true` trusts that header **only from loopback**; never expose the loopback service through an untrusted forwarding hop. No WebSocket upgrade is required. Do not cache API responses or add wildcard CORS.

The frontend's `SIGNAL_URL` and CSP allow only `https://signal.d0xd.com` (plus its own origin for local testing). A different production endpoint requires updating both and deploying the site. Publish the backend and verify it **before enabling/deploying the updated default automatic pairing flow**. Manual pairing remains available if the service is unavailable.

## Acceptance check

1. Open the updated site in two browsers and choose Automatic pairing. Create an invite; share only the single link.
2. Open it in the second browser. Merely opening it must not claim it. Select **View files**. No reply-code copying is required.
3. Optionally compare the full pairing checks under Advanced (or require this before connecting), then approve a single file or batch. File selection creates the sender’s link and the file offer automatically. Check the actual saved bytes.
4. Reusing the link in a third browser must fail. Cancelled or expired invitations require a fresh link. Service restarts lose pending rooms; existing peer transfers continue.
5. With REST credentials configured, use **Relay-only test** in both browsers before pairing. Verify a `relay` candidate and selected/nominated relay route in Connection details. A successful health check or populated configuration does not prove real TURN connectivity.
6. Test across the actual Wi-Fi/mobile networks and with a suitably large disposable file. Local mocked tests cannot establish DNS/TLS/relay/firewall compatibility on the VPS.

## Limits and API

Rooms contain only one validated offer and answer, role-separated hashed capabilities and minimal rate-limit metadata. No file names/contents, accounts, databases, uploads or durable logs are stored by the application. Owners and receivers are limited to one claim/answer; one owner long poll per room is permitted. The owner requests metadata deletion after applying the answer; cancellation requests deletion too. If a cleanup request cannot reach the service, expiry still bounds retention to the room lifetime (with the periodic sweep). Process exit loses all rooms. The service is trusted with SDP/address metadata; retain out-of-band peer verification because encrypted transport alone does not prove identity.

Defaults: 200 rooms globally, 10 active rooms per observed source IP, 6 creations per minute/IP, 240 API requests/minute/IP, 4096 rate-limit buckets, 128 KiB bodies, 512 HTTP connections, 15-second long polls, ten-minute room expiry. Bounds are enforced independently of the browser. Configure `MAX_ROOMS`, `PER_IP_ROOMS` and `CREATE_LIMIT` only within validated limits. Shared NATs can hit per-IP limits; do not solve that by blindly trusting client-supplied forwarding headers. Role capabilities travel only in Authorization headers and the invite fragment; never put them in query strings.

Routes: `POST /v1/rooms`, owner `PUT /v1/rooms/:id/offer`, single-use `POST /v1/rooms/:id/join`, receiver `PUT /v1/rooms/:id/answer`, owner long-poll `GET /v1/rooms/:id/answer`, authenticated `DELETE /v1/rooms/:id`, and public `GET /health`. All API routes require an exact allowed Origin and return no-store responses. There is no list/search endpoint.
