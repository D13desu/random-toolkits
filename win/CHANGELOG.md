# Windows Toolkit changelog

## 0.43.1

- Increase the selectable ETW capture maximum from two minutes to ten minutes (600 seconds), enforced by both the UI and native consumer/guardian. Keep the 15-second default and independent resource/history bounds.

- Fix ETW file captures ending almost immediately on busy processes: remove the native lifetime 2,000-event stop. Continue until the selected duration, explicit stop, target exit or an error; retain the latest 1,000 rows / 8 MiB independently.
- Bound native UI emissions to 200 target events per second and throttle stats to once per second, reporting intentional rate-limited omissions separately from ETW/queue loss. Capture streaming no longer has the inventory-only 16 MiB lifetime output ceiling.
- Consume stdout incrementally through bounded byte reads and a stateful strict UTF-8 decoder; add real Windows checks that live frames/events arrive before helper exit and busy captures survive more than 2,000 target events.
- Explicitly label CAPTURING, CAPTURE PAUSED, CAPTURE STOPPING and CAPTURE ENDED, show elapsed/requested time and native stop reason, and retain cleanup uncertainty. Update the verified helper contract to 0.1.1.

## 0.43.0

- Add standalone ETW Live Explorer (main menu 22): registered provider/GUID search, bounded TDH manifest schemas/keywords/levels, read-only active-session configuration/visibility and process/file real-time proof-of-concept presets. Registry/DNS remain deferred.
- Build a small native ETW/TDH helper in CI with Windows SDK 10.0.26100.0; verify source/executable hashes and embed the binary pin in the launcher. No endpoint compilation, package runtime installation or unverified execution.
- Start only explicitly confirmed, uniquely named temporary system-logger sessions. A separate owning guardian verifies handle/name/GUID, stops on consumer exit/cancellation/duration and never takes over existing sessions or changes autologgers.
- Pin target process creation identity, validate issuing-thread intervals where needed, retain safe decoded metadata and mark missing/unknown fields/correlations. File paths and IRP start/end intervals are best-effort; requested bytes are not completed bytes or disk latency.
- Add bounded queues/caches/duration/history, view pause/filter/details/exports and explicit loss/coverage counters. No contents, packet payloads, command lines, credential payloads or automatic uploads.
- Separate synthetic record/identity/correlation/cleanup tests from real Windows provider and owned synthetic-workload ETW smoke checks on PowerShell 5.1/7.

## 0.42.0

- Add OneDrive troubleshooting (main menu 21): current-user OneDrive/SharePoint sync-root overview, native states/labels/messages/quota, user/session/client/version context, local capacity and a link to the existing suspected-file lock finder.
- Build an attributed MIT-derived x64 native collector in CI from reviewed vendored source with Windows SDK 10.0.26100.0. Embed the executable SHA-256 in published launchers, verify and pin the file before execution, and bound child process runtime/output. Never compile on clients, trust a downloaded checksum manifest or register compatibility COM DLLs.
- Map all six authoritative StorageProviderState values, preserve unknowns, and distinguish missing roots, unsupported Windows/API, wrong user/SYSTEM, stopped clients, query failures and partial/malformed/crashed collections.
- Add five-second target monitoring with view-only pause/stop/refresh, highlighted transitions and consecutive observed state time. Retain the latest 60 samples within an 8 MiB data budget for existing local JSON/CSV exports; prolonged Syncing is not labeled failure.
- Add synthetic provider/control tests and CI-native process fixtures. Real Windows collector startup is checked separately from live OneDrive/SharePoint integration, which remains a manual test requirement.

## 0.41.0

- Add Storage → Shadow copies / file recovery: local volume/snapshot selection, UTC dates, filterable arrow-key folder browsing and bounded filename search, with JSON/CSV inventory/search exports.
- Read existing snapshots directly through read-only native handles; revalidate snapshot GUID/volume/device before and after reads. Never create/delete/expose snapshots, follow reparse points, hydrate cloud files or fall back to live originals.
- Copy one selected file to a fresh local recovery folder after preview/confirmation. Stage partial output, verify byte count and source identity, and rename without replacement. Preserve a starting receipt and a final JSON recovery report; no overwrite, in-place restore or automatic opening/execution.
- Require Administrator and PowerShell 5.1+; keep denied/unsupported/disappearing sources and traversal limits explicit. Add synthetic path/search/recovery tests plus safe native destination tests on Windows; no real snapshots are altered by tests.

## 0.40.0

- Add Hyper-V → 8 → Live resource pressure with GUID-scoped VM CPU/assigned-memory/dynamic demand, hypervisor LP total-run context, root-partition memory/commit and all-workload backing-volume I/O context.
- Compute disk throughput/latency from two raw samples with verified counter type/clock metadata and actual provider intervals; distinguish warm-up, no completed I/O, missing/reset counters and unsupported storage from measured zero. Do not infer guest health or saturation from a single metric.
- Provide a two-second target refresh, pause/details/export, bounded source queries and retention of the latest 30 samples. Never enable/reset resource metering, repair counters, probe guest IPs or change VM settings. Unsupported CSV/mount-point/SMB/pass-through mappings remain explicit source gaps.

## 0.39.0

- Add Hyper-V → 7 → Emergency actions: arrow-key VM selection or explicit VM GUID input for last-resort termination of one verified local vmwp.exe worker.
- Resolve the GUID through Msvm_ComputerSystem.ProcessID, validate the exact process/image/command-line GUID/creation time, verify standalone or stable local cluster ownership, preview data-loss impact, require high-impact confirmation plus an exact typed phrase, then revalidate twice before acting.
- Pin a verified native process handle to prevent PID-reuse targeting, restrict native DLL loading to System32, preserve uncertain exit/error outcomes and dispose handles. No process-name/bulk kill, arbitrary PID input, remote/cluster-owner fallback, automatic retry, policy changes or recovery.
- Add isolated mocked safety tests and native interop compilation checks on PowerShell 5.1/7. No live process termination is used by tests.

## 0.38.1

- Parse Hyper-V integration-service results into readable service findings with scoped PASS/WARNING/FAIL/INFO/UNKNOWN states, explanations and suggested next checks. Account for configured disabled state, stopped/saved/paused and transitional VMs, protocol mismatch, contact loss and reported errors.
- Show interpreted counts in the report header and exports, plus per-service summaries directly in menu rows. Preserve original values/descriptions and native status data; unknown status names/numbers and unavailable sources never become a green OK result.
- Keep collection read-only; parsing does not enable services, update guests, restart VMs or change saved-state removal.

## 0.38.0

- Add read-only Hyper-V menu options 4–6: Test-VHD disk usability, guest integration services, and VM networking (adapters, attached switches, VLANs and standard adapter ACLs).
- Reuse VM selection, disk/checkpoint root discovery and JSON/CSV reports. Preserve native Boolean test results, protocol/state context, exact adapter/switch identities and partial per-source failures; no guest IP probes or configuration changes.
- Bound native usability tests to 64 distinct local roots and a separate 30-second budget, integration/adapter inventory to 128 entries, standard ACLs to 128 per adapter, and networking to a 30-second/2,000-finding budget checked between calls. Missing commands, unsupported paths and in-use/access errors stay explicit UNKNOWN coverage.

## 0.37.0

- Add Hyper-V troubleshooting (main menu 20): filterable arrow-key VM selection, VMMS/Worker failure evidence, disk/checkpoint parent chains and containing-volume free space, with JSON/CSV reports and partial coverage.
- Add local-host saved-state removal only for Saved/SavedCritical VMs: Administrator check, explicit host/name/VM ID/state and impact preview, typed VM ID, post-confirmation identity/state revalidation, native confirmation and post-state observation. Support WhatIf; no name/wildcard/bulk targeting.
- No VM start/resume/shutdown, checkpoint creation/deletion, mounting, disk repair, merging or automatic dependency installation. Local-host scope and bounded historical/metadata evidence are documented.

## 0.36.0

- Add read-only Browser inspection under Windows Security (11): current-account Chrome/Edge extension files and metadata, homepage/startup/search preferences, notification exceptions, Firefox profiles/preferences/add-ons, browser policies and current/public Desktop/Start Menu shortcuts.
- Preserve source paths, read timestamps, incomplete coverage and review explanations; reuse filterable menus, full details and non-overwriting JSON/CSV exports. No browsers/extensions are launched, settings changed or dependencies installed.
- Bound file reads, profile/extension counts, shortcut traversal and collection duration; skip network/out-of-scope/reparse-point paths. Explicitly report unsupported Firefox notification/search databases, installation policies and custom browser roots instead of a clean verdict.

## 0.35.2

- Fix menu pagination to reserve header, description and command rows before calculating visible entries, including after terminal resizing.
- Compact Recent changes timeline entries to two lines: UTC/category/action and subject/change. Full source identifiers, messages and XML remain available on selection and in exports.

## 0.35.1

- Move the copy-only SQL Server query library to `/sql-query/` in Browser Workbench; remove its embedded code and main-menu entry from the Windows launcher.
- Renumber File and content search, File lock finder and Recent changes timeline to 17, 18 and 19; their diagnostic behavior is unchanged.

## 0.35.0

- Add Active Directory Replication Health under Network → Active Directory and time, with quick/detailed replication, queues/topology, DNS, time, selected DC-to-DC RPC and consolidated report options.
- Preserve structured failure codes, last-success timestamps, FSMO/controller inventory, pending operations, Directory Service events, localized native output and explicit PASS/WARNING/FAIL/UNKNOWN coverage.
- Reuse shared menus, RPC endpoint enumeration and non-overwriting JSON/CSV exports. Verify the source DC before remote TCP tests; no local substitution, dynamic port scan, forced replication or configuration change.
- Limit DCDiag DNS to read-only basic/record-registration tests rather than its default dynamic-update-inclusive suite. Add bounded worker, safety, partial-result and export tests.

Earlier releases predate this Windows-specific changelog; `win/VERSION` remains authoritative.
