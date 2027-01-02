# Architecture and maintenance guide

This document explains how Random Toolkits is assembled, tested, and published. It is written for a maintainer who wants to add a script, menu tool, Event Log shortcut, or registry tweak without having to rediscover the build.

The project borrows the useful "editable parts are assembled into a self-contained PowerShell file" idea described in [WinUtil's architecture guide](https://winutil.christitus.com/code-reference/architecture/), but this repository is smaller and does not use WPF or JSON feature definitions.

## The five-minute mental model

```text
Editable Windows modules ─┐
                          ├─ tests/Sync-WindowsToolkit.ps1
Windows-Toolkit.ps1 ──────┤       │
                          │       └─ win/index.html
Disk-Usage.ps1 + C# ──────┘          (raw PowerShell web endpoint)

M365-Toolkit.ps1 ── hash ──> Launch-M365.ps1 ──> m365/index.html

lin/modules/*.sh ──> tests/Sync-LinuxToolkit.ps1 ──> lin/Linux-Toolkit.sh
                                                     └─> lin/index.html

push / pull request
        │
        └─ GitHub Actions: sync → CI-safe tests → upload artifact
                                      │
                                      └─ main only: deploy to GitHub Pages
```

- `win/Windows-Toolkit.ps1` is the Windows entry point and assembled release file.
- Some sections of that file are generated from `win/modules/*.ps1`; other sections are maintained directly in the entry point.
- `win/index.html` is not HTML. It is a byte-for-byte PowerShell copy served by GitHub Pages so `irm https://tools.d0xd.com/win | iex` works.
- The same pattern is used for `m365/index.html`, but its launcher downloads and verifies `M365-Toolkit.ps1` before running it.
- `lin/modules/*.sh` are assembled into the self-contained Linux release and copied byte-for-byte to `lin/index.html` for `curl https://tools.d0xd.com/lin/ | bash`.
- `dfir-win/modules/*.ps1` and `dfir-win/rules/nemesiis.json` are embedded with the shared Windows menu engine by `tests/Sync-DFIR.ps1`. The assembled `dfir-win/DFIR-Toolkit.ps1` is copied byte-for-byte to `dfir-win/index.html`. See [DFIR collection and rule maintenance](dfir-win/README.md).
- Files in `tests/Sync-*.ps1` are build scripts despite living under `tests/`.
- Never hand-edit a generated toolkit `index.html`. Run the appropriate sync script instead. The root homepage and `editor/index.html` are maintained HTML sources.

Printer diagnosis is maintained in `win/modules/Printer-Diagnostics.ps1`, embedded by `tests/Sync-PrinterDiagnostics.ps1`, and registered first in the Printing category. Its synthetic tests mock printer/event data and use only loopback sockets to validate endpoint handshakes.

Packet Monitor is maintained in `win/modules/Pktmon.ps1`, embedded by `tests/Sync-Pktmon.ps1`, and registered under network connectivity. `Test-Pktmon.ps1` mocks machine-wide changes; `Test-PktmonNative.ps1` only queries native help/status/filters.

NPS audit controls are maintained in `win/modules/Nps-Audit.ps1`, embedded by `tests/Sync-NpsAudit.ps1`, and registered under Windows Security. `Test-NpsAudit.ps1` mocks policy changes and event queries; `Test-NpsAuditNative.ps1` only queries the NPS subcategory on Windows.

RPC diagnostics are maintained in `win/modules/Rpc-Diagnostics.ps1`, embedded by `tests/Sync-RpcDiagnostics.ps1`, and registered under Network connectivity. `Test-RpcDiagnostics.ps1` tests target handling, pinned endpoint probes and mocked diagnosis; `Test-RpcDiagnosticsNative.ps1` only enumerates localhost RPC endpoints on Windows.

Linux storage diagnostics use `lin/helpers/StorageInspector.py` (standard-library Python), embedded as a Bash heredoc function by `tests/Sync-LinuxToolkit.ps1`, with `lin/modules/StorageDiagnostics.sh` providing menus. `Test-StorageDiagnostics.py` exercises unlinked file allocation/deduplication, permissions, caps, device filtering, scan failures and source/endpoint parity. Keep the helper's heredoc terminator `D0XD_STORAGE_PY` out of its standalone content.

AD Replication Health is maintained in `win/modules/Ad-ReplicationHealth.ps1`, embedded by `tests/Sync-AdReplicationHealth.ps1` and exposed as `ad-replication-health` under the AD category. It reuses the existing RPC native helper, shared menus and `Export-PcSearchResults`. Owned background jobs bound structured/native/remoting work, and selected-source workers verify FQDN/DC role before `Test-NetConnection`. `Test-AdReplicationHealth.ps1` mocks AD/RPC/native evidence; `Test-AdReplicationHealthWorkers.ps1` exercises real job timeout/error cleanup and existing export semantics without AD traffic. Operational scope, DNS safety adjustment and official references are documented in `win/AD-REPLICATION-HEALTH.md`.

SentinelOne's `s1/modules/{Api,Views,Events,EventMenu,Resume,BulkExport,Menu}.ps1` and the shared Windows menu engine are embedded into `s1/S1-Toolkit.ps1` by `tests/Sync-S1.ps1`. `s1/VERSION` drives the release version, while `s1/index.html` matches `Launch-S1.ps1` and pins the assembled toolkit SHA-256. It requires PowerShell 7.4+ with no SDK installation. Its MGMT boundary permits only GET agents/threats; a separate SDL boundary allows launch/poll/cleanup of session-owned read-query jobs. Both reject redirects and redact credentials before caching/export. `Test-S1.ps1`, `Test-S1Events.ps1`, `Test-S1BulkExport.ps1` and `Test-S1Resume.ps1` run on Linux and Windows PowerShell 7 with synthetic HTTP, not in the Windows PowerShell 5.1 suite. See `s1/README.md` for token scope, privacy, pagination and live-validation limits.

## Repository map

```text
.
├── .github/workflows/build-site.yml  # CI build and Pages deployment
├── CNAME                             # tools.d0xd.com custom domain
├── .nojekyll                         # serve files without Jekyll processing
├── ARCHITECTURE.md                   # this guide
├── win/
│   ├── Windows-Toolkit.ps1           # Windows source, assembler target, release
│   ├── index.html                    # generated web copy of the release
│   ├── modules/                      # independently maintained feature blocks
│   └── disk/
│       ├── Disk-Usage.ps1            # standalone disk tool and assembler target
│       ├── MftScanner.cs             # source embedded into Disk-Usage.ps1
│       └── index.html                # generated web copy of Disk-Usage.ps1
├── m365/
│   ├── Launch-M365.ps1               # web launcher; checksum is generated
│   ├── M365-Toolkit.ps1              # downloaded M365 program
│   └── index.html                    # generated copy of the launcher
├── lin/
│   ├── modules/                      # authoritative Bash feature modules
│   ├── Linux-Toolkit.sh              # generated self-contained Linux release
│   ├── VERSION                       # Linux semantic version
│   └── index.html                    # generated web copy of the release
└── tests/
    ├── Sync-Site.ps1                 # complete build entry point
    ├── Sync-WindowsToolkit.ps1       # orchestrates Windows sync scripts
    ├── Sync-M365.ps1                 # builds the M365 launcher endpoint
    ├── Sync-<Feature>.ps1            # inserts one module into the release
    └── Test-*.ps1                    # focused PowerShell tests
```

`experiments/` contains prototypes. Nothing there is published unless a build script explicitly copies or embeds it.

Current modular blocks cover health, certificate and TLS diagnostics, shared menus, network connections/discovery, registry tweaks, startup tasks, system maintenance, cleanup, SQL Server snippets, and Sysinternals Live launchers. Their filenames and marker pairs are the definitive inventory.

## Source of truth: what to edit

| Change | Edit this | Then run |
| --- | --- | --- |
| Existing modular feature | `win/modules/<Feature>.ps1` | `tests/Sync-WindowsToolkit.ps1` |
| Event Log presets/browser | `win/Windows-Toolkit.ps1` | `tests/Sync-WindowsToolkit.ps1` |
| Network check/category or main menu | `win/Windows-Toolkit.ps1` | `tests/Sync-WindowsToolkit.ps1` |
| Standalone disk PowerShell | `win/disk/Disk-Usage.ps1` | `tests/Sync-WindowsToolkit.ps1` |
| MFT scanner implementation | `win/disk/MftScanner.cs` | `tests/Sync-WindowsToolkit.ps1` |
| M365 program | `m365/M365-Toolkit.ps1` | `tests/Sync-M365.ps1` |
| M365 launcher behavior | `m365/Launch-M365.ps1` | `tests/Sync-M365.ps1` |
| Linux feature or menu | `lin/modules/*.sh` | `tests/Sync-LinuxToolkit.ps1` |
| Published `win/index.html`, `win/disk/index.html`, or `m365/index.html` | Do not edit directly | Generated by sync |

The modular blocks currently have matching markers in `Windows-Toolkit.ps1`, for example:

```powershell
# BEGIN REGISTRY TWEAKS
# content replaced by Sync-RegistryTweaks.ps1
# END REGISTRY TWEAKS
```

The module file is authoritative inside those markers. A sync overwrites edits made directly inside a marked block. Code outside marked blocks is maintained directly in `Windows-Toolkit.ps1`.

## Windows toolkit runtime

### Startup

`Windows-Toolkit.ps1` accepts these modes:

- No arguments: validate Windows/PowerShell and open `Start-WindowsMenu`.
- `-NoMenu`: define functions but do not start the UI; tests use this.
- `-Check <id>`: run a registered check without the menu.
- `-Target`, `-Port`, and `-DomainController`: supply input to command-line checks.

The entry point at the bottom of the file is intentionally small. Keep function definitions above it so dot-sourcing with `-NoMenu` exposes everything to tests.

### Menu model

There are two common menu styles:

1. Registry-style functions such as `Start-PcRegistryMenu` build their own `New-PcMenuItem` objects and dispatch a `switch` directly.
2. Registered checks use `Get-NetworkChecks`, `Get-AdChecks`, or `Get-NetworkRepairs`. A category in `Get-NetworkCategories` lists action IDs, and `Get-NetworkMenuItems` turns them into numbered menu rows.

A registered action looks like this:

```powershell
[pscustomobject]@{
    Key      = 'example'
    Id       = 'example'
    Name     = 'Example read-only check'
    MinPS    = '5.0'
    Commands = @('Get-Service')
    Admin    = $false
    Action   = { param($target, $port) Get-Service }
}
```

`Get-NetworkAvailability` checks the PowerShell version, required commands, and administrator token both before display and before invocation. This prevents a disabled menu row from being bypassed through `-Check`.

### Safety convention

Use these labels consistently:

- `Check`: read-only inspection.
- `Browse`: read-only interactive inspection.
- `Menu`: another menu.
- `Change`: writes system state and must explain its scope.

Any change should:

1. Show exactly what it will change.
2. Check prerequisites and administrator requirements.
3. Ask for explicit confirmation.
4. Use `SupportsShouldProcess` when practical.
5. Verify the result by reading it back.
6. Provide undo/restore information.
7. Avoid automatic elevation, reboot, or unrelated remediation.

## How to add things

### Add a small read-only tool to an existing category

This is the shortest path for a command or diagnostic.

1. Add a function in `win/Windows-Toolkit.ps1` outside generated markers, or add it to the appropriate existing module.
2. Add one object to `Get-NetworkChecks`.
3. Add its `Id` to the `Checks` array of the desired object in `Get-NetworkCategories`.
4. Add a focused `tests/Test-<Feature>.ps1` test with external commands mocked.
5. Run the build and tests described below.

Example function:

```powershell
function Get-PcExampleStatus {
    Get-Service -Name EventLog -ErrorAction Stop |
        Select-Object Name, Status, StartType
}
```

Example registry entry in `Get-NetworkChecks`:

```powershell
[pscustomobject]@{
    Key='example'; Id='example'; Name='Example service status'
    MinPS='5.0'; Commands=@('Get-Service'); Admin=$false
    Action={ param($target,$port) Get-PcExampleStatus }
}
```

Then add `'example'` to a category's `Checks=@(...)` list. IDs must be unique and every registered action should be reachable from a category; `Test-NetworkMenus.ps1` checks this.

### Add an Event Log shortcut

Event presets are the objects returned by `Get-PcEventLogChoices` in `win/Windows-Toolkit.ps1`:

```powershell
[pscustomobject]@{
    Name='Example component'
    Log='Microsoft-Windows-Example/Operational'
    Purpose='What this log helps diagnose'
    Directories=@('client','automation')
}
```

`Directories` controls where the shortcut appears. Use one or more IDs returned by `Get-PcEventLogDirectories`: `client`, `server`, `automation`, or `security`.

Use the exact channel name shown by:

```powershell
Get-WinEvent -ListLog *Example* |
    Select-Object LogName, IsEnabled, RecordCount
```

The menu checks whether the channel exists and is enabled; it does not enable logging. After adding the object:

1. Add the expected channel to `tests/Test-EventLogMenu.ps1`.
2. Run `tests/Sync-WindowsToolkit.ps1`.
3. Run `tests/Test-EventLogMenu.ps1` and `tests/Test-EventPreviews.ps1`.

For a shortcut inside another category, register an action that calls:

```powershell
Start-PcEventBrowser 'Microsoft-Windows-Example/Operational'
```

### Add a registry tweak

Registry code lives in `win/modules/Registry-Tweaks.ps1`. The current implementation has hard-coded tweak IDs for Outlook, the RDP client warning dialog, the RDP client transport, and the RDP Session Host transport. Adding another tweak means updating all places whose `ValidateSet` or `switch` enumerates those IDs and placing it under the appropriate end-user device or server menu.

For every tweak, record:

- Display name and stable ID.
- PowerShell provider path such as `HKCU:\Software\...`.
- `.reg` path such as `HKEY_CURRENT_USER\Software\...`.
- Value names, registry types, and exact enabled/reset behavior.
- Whether it is per-user or machine-wide.
- Whether administrator access is required.
- Conflicting policy paths or application state that make the change unsafe.

Follow the existing transaction:

```text
inspect current types/values
        ↓
show proposed change and warnings
        ↓
ShouldProcess + explicit y/N prompt
        ↓
write a .reg undo file under LocalAppData
        ↓
apply with ErrorAction Stop
        ↓
read back and compare
```

Do not silently turn reset into a guessed default. Reset should normally remove the override so Windows or policy supplies its default. Test the module directly in `tests/Test-RegistryTweaks.ps1`; its registry and process operations are mocked, so CI does not change a real registry.

### Add a new top-level feature module

Use a module when a feature is large enough to maintain separately.

1. Create `win/modules/Example-Feature.ps1` containing function definitions only. Do not start the menu at file load time.
2. Choose unique markers and insert them in `win/Windows-Toolkit.ps1` before the final entry-point code:

   ```powershell
   # BEGIN EXAMPLE FEATURE
   # END EXAMPLE FEATURE
   ```

3. Copy an existing `tests/Sync-<Feature>.ps1` to `tests/Sync-ExampleFeature.ps1` and change:

   - module filename;
   - begin/end markers;
   - marker error message.

4. Add `Sync-ExampleFeature.ps1` to `$syncScripts` in `tests/Sync-WindowsToolkit.ps1`.
5. Add the menu function to `Start-WindowsMenu`, or register its actions and category.
6. Add `tests/Test-ExampleFeature.ps1`.
7. Run a full sync twice. The second run should make no changes; this is an idempotence check.

The sync script should replace only text between its unique markers, preserve UTF-8 without a BOM, and copy the assembled launcher to `win/index.html`.

### Add a standalone downloadable script or tool

Choose a permanent URL below `win/`, for example `win/example/`.

Recommended layout:

```text
win/example/
├── Example.ps1       # source
├── README.md         # requirements, safety, use, limitations
└── index.html        # generated byte-for-byte endpoint
```

Add `tests/Sync-Example.ps1` to parse/assemble the source, copy it to the endpoint, and compare SHA-256 hashes. Call that sync script from `Sync-WindowsToolkit.ps1`. If the main toolkit downloads a binary or archive:

- pin a version and SHA-256;
- use HTTPS;
- download to a toolkit-owned temporary directory;
- verify before executing;
- reject hash/version mismatches;
- clean up only paths proven to belong to the toolkit;
- show the download and privilege requirements in the menu.

### Add a main-menu section

In `Start-WindowsMenu`:

1. Add a `New-PcMenuItem` with an unused key.
2. Add the same key to the `switch` and call the section's start function.
3. Update `win/README.md`.
4. Update or add menu reachability tests.

Keep numbering stable when possible; users may build habits or documentation around it.

## The build in detail

### Windows build

`tests/Sync-WindowsToolkit.ps1` runs feature sync scripts in a fixed order.

- `Sync-DiskMft.ps1` embeds `MftScanner.cs` between C# markers in `Disk-Usage.ps1`, then creates `win/disk/index.html`.
- Each feature sync script replaces one marked block in `Windows-Toolkit.ps1` from its module.
- `Sync-Site.ps1` also runs `Sync-SqlSnippets.ps1`, which validates `sql-query/sql/snippets.ps1` and its `.sql` files and generates the browser-only `sql-query/catalog.mjs`. It does not inject SQL code into the Windows launcher.
- Each sync also copies the current assembled launcher to `win/index.html`; the final copy contains all preceding replacements.
- The orchestrator compares SHA-256 hashes of both published endpoints with their source files and fails on a mismatch.

Because the build writes assembled content back into `Windows-Toolkit.ps1`, running it can legitimately modify tracked files. Review the diff before committing.

### M365 build

`tests/Sync-M365.ps1`:

1. Parses `M365-Toolkit.ps1`.
2. Calculates its SHA-256.
3. Replaces the single `$expectedHash` value in `Launch-M365.ps1`.
4. Parses the updated launcher.
5. Copies it to `m365/index.html`.
6. Verifies the launcher and endpoint hashes match.

At runtime the launcher downloads `M365-Toolkit.ps1` from the same site, verifies that generated checksum, and only then runs the local downloaded file.

## GitHub Actions, line by line

The only workflow is `.github/workflows/build-site.yml`.

### Triggers

| Event | Build? | Deploy? |
| --- | --- | --- |
| Push to any branch | Yes | Only when the ref is `main` |
| Pull request | Yes | No |
| Merge queue (`merge_group`) | Yes | No |
| Manual `workflow_dispatch` | Yes | Only if run on `main` |

This lets proposed changes prove that the site assembles without publishing them.

### `build` job

The build job runs on a fresh Ubuntu runner:

1. `actions/checkout@v4` checks out the commit.
2. PowerShell runs `./tests/Sync-Site.ps1`, which builds Windows and M365 endpoints.
3. PowerShell runs `./tests/Test-RegistryTweaks.ps1` with `LOCALAPPDATA` redirected to the runner's temporary directory.
4. PowerShell runs `./tests/Test-M365MenuEngine.ps1`.
5. PowerShell runs `./tests/Test-SysinternalsLauncher.ps1`.
6. `actions/upload-pages-artifact@v3` uploads the repository working tree (`path: .`) after generation as the Pages artifact.

The Ubuntu build retains a small cross-platform smoke-test set so assembly and portable modules fail quickly without waiting for a Windows runner.

The build job has only `contents: read`, so it cannot push generated files back to the repository.

### `windows-tests` job

The Windows job runs `tests/Invoke-WindowsTests.ps1 -Suite Safe` on `windows-latest`, once with PowerShell 7 and once with Windows PowerShell 5.1. The runner starts every test in a fresh process of the same PowerShell edition so function overrides, global variables, and loaded C# types cannot leak between tests. It also fails when a new Windows `Test-*.ps1` file has not been assigned to the Safe, Live, or Artifact suite.

The manifest deliberately excludes:

- `Test-M365MenuEngine.ps1`, which belongs to the separate M365 toolkit;
- `Test-MftAllocationLive.ps1`, `Test-MftLive.ps1`, and `Test-MftWofLive.ps1`, which are elevated or live-filesystem checks;
- `Test-DiskHelperLauncher.ps1`, which requires a separately built package passed through `-PackagePath`.

Run the excluded groups explicitly with `-Suite Live` or `-Suite Artifact`. Live JSON reports default to a `random-toolkits-test-reports` directory below TEMP; use `-ReportDirectory` to retain them elsewhere. `-Suite All` requires the disk-helper package path and also runs the live checks. Deployment waits for both `build` and `windows-tests`.

### `deploy` job

The deploy job:

- waits for `build` through `needs: build`;
- runs only for `main`, excluding pull requests and merge queue events;
- receives `pages: write` and `id-token: write` only for this job;
- publishes the uploaded artifact with `actions/deploy-pages@v4`;
- reports the final Pages URL through the `github-pages` environment.

Deployment does not run tests again. It publishes exactly the artifact produced by the successful build job.

### Why the endpoint is named `index.html`

GitHub Pages serves a directory's `index.html` at the directory URL. The content does not have to be HTML for `Invoke-RestMethod`; here it is raw PowerShell. That gives the short `/win` and `/m365/` commands while retaining ordinary static hosting.

`CNAME` connects the Pages site to `tools.d0xd.com`, and `.nojekyll` prevents Jekyll from transforming or excluding static content.

## Local maintenance workflow

From the repository root in PowerShell:

```powershell
# 1. Edit the authoritative source/module.

# 2. Assemble every published endpoint.
pwsh -NoProfile -File ./tests/Sync-Site.ps1

# 3. Review exactly what generation changed.
git status --short
git diff --check
git diff

# 4. Run focused tests for the edited area, for example:
pwsh -NoProfile -File ./tests/Test-EventLogMenu.ps1
pwsh -NoProfile -File ./tests/Test-RegistryTweaks.ps1
pwsh -NoProfile -File ./tests/Test-NetworkMenus.ps1
pwsh -NoProfile -File ./tests/Test-WindowsToolkit.ps1
```

Run the complete CI-safe Windows suite with:

```powershell
pwsh -NoProfile -File ./tests/Invoke-WindowsTests.ps1 -Suite Safe
```

List a suite without executing it:

```powershell
pwsh -NoProfile -File ./tests/Invoke-WindowsTests.ps1 -Suite Live -List
```

Use Windows PowerShell 5.1 as well as PowerShell 7 when changing shared Windows code:

```powershell
powershell.exe -NoProfile -File .\tests\Test-WindowsToolkit.ps1
pwsh.exe       -NoProfile -File .\tests\Test-WindowsToolkit.ps1
```

Tests named `*Live*`, performance measurements, and scripts that require elevation are intentionally specialist/manual checks. Read their parameters and comments before running them.

Before pushing:

- The second `Sync-Site.ps1` run produces no new diff.
- Generated endpoint hashes match their sources.
- PowerShell 5.1-compatible syntax is used where the toolkit promises 5.0+ support.
- New system-changing behavior has confirmation, verification, and undo guidance.
- External commands are mocked in automated tests.
- `win/README.md` or `m365/README.md` describes the user-visible feature.
- No reports, credentials, local paths, or investigation data are staged.

After pushing, open the Actions run named **Build and deploy tool site**. For a `main` push, verify both the `build` and `deploy` jobs. For a pull request, only `build` is expected.

## Troubleshooting

### My module edit disappeared

You probably edited inside a generated marker in `Windows-Toolkit.ps1`. Make the change in the matching `win/modules/*.ps1` file and sync again.

### My web command still runs old code

Check, in order:

1. The authoritative source was edited.
2. `Sync-Site.ps1` updated the matching `index.html`.
3. The generated file was included in the commit, if you keep generated files committed.
4. The Actions `build` job passed.
5. The `deploy` job ran on `main` and passed.
6. You are testing the intended custom-domain URL.

### The build says markers are missing

The begin/end strings in the sync script must exactly match one unique pair in `Windows-Toolkit.ps1`. Restore or correct the markers; do not weaken the check.

### The M365 checksum check fails

Run `tests/Sync-M365.ps1` after editing either M365 file. It expects exactly one 64-hex-character `$expectedHash` assignment in the launcher.

### A feature works locally but not in Actions

The build runner is Ubuntu. Assembly and mocked tests must not call Windows-only commands at file-load time. Put Windows calls inside functions/actions and test them with mocks. Runtime-only Windows behavior should be validated separately on Windows.

## Sensible future improvements

The current design is deliberately simple, but these changes would lower maintenance cost further:

1. Add a `Test-All.ps1` orchestrator that declares which tests are safe for CI, then call it from the workflow.
2. Replace one-sync-script-per-module duplication with a data table of module filename and marker pair.
3. Move Event Log preset data and simple check metadata into `.psd1` files once the schemas stabilize.
4. Add an idempotence CI step that runs `Sync-Site.ps1` twice and fails if the second run changes hashes.
5. Upload only explicit public site paths if repository-internal files should not be part of the Pages artifact.

Make those as separate, tested changes. The present architecture works without them, and this guide describes the code as it exists now.

## Synology DSM module

`lin/modules/SynologyCore.sh`, `SynologySMB.sh`, `SynologyACL.sh`, `SynologyOffice.sh` and `SynologyDiagnostics.sh` are assembled before the main menu by `tests/Sync-LinuxToolkit.ps1`. They share existing output/input helpers and do not alter PATH. `tests/Test-SynologyToolkit.sh` uses the supplied production command matrix and mocked DSM/Samba outputs; `tests/Test-SynologyTransactions.py` exercises the embedded move helper in isolated temporary filesystem fixtures. CI runs the Synology suite separately from the generic Linux suite. No production NAS is available in CI.

## Driver update visibility

Maintain `win/modules/Driver-Updates.ps1`; `tests/Sync-DriverUpdates.ps1` embeds it in the `DRIVER UPDATE VISIBILITY` block before copying the Windows endpoint. `tests/Sync-WindowsToolkit.ps1` invokes that assembler, and `tests/Test-DriverUpdates.ps1` is classified as a mocked Safe Windows test. WUA objects stay local to each scan/action and are released; menus retain metadata only. The only state write is one revalidated driver's `IsHidden` property, followed by a fresh search for the exact identity/revision. No update-source or managed-policy overrides are used.

## M365 release version and terminal layouts

`m365/VERSION` supplies the semantic release version. `tests/Sync-M365.ps1` synchronizes the toolkit declaration/comment, launcher version, README heading, embedded menu engine, SHA-256 and published launcher. The runtime banner/cache path reference those declarations rather than separate literals. Record page size reserves measured header rows plus command/navigation/input space; incremental repaint uses no-newline writes. Tests simulate terminal height/cursor movement, a long forwarding-report footer, pagination and resize.

## Browser editor build

The root `index.html` and `browser/` assets are the local browser workbench. `editor/index.html` adds a separate text editor, sharing the workbench palette while loading its own bundled CodeMirror application. Maintain `editor/src/app.mjs`, `editor/src/files.mjs` and `editor/editor.css`; build with `npm ci --prefix editor` and `npm run build --prefix editor`. Commit `editor/dist/editor.js`, generated third-party notices and the dependency lockfile.

The Pages build performs that bundle step and the file-codec/recovery tests before publication, then removes `editor/node_modules` from the artifact. No runtime CDN or network API is used. Recovery storage is explicitly opt-in. See `editor/README.md` for file permissions, download fallback, encoding limits and the optional browser integration suite.

## Background browser comparisons

The homepage runs comparisons through `browser/diff-client.mjs` and a disposable module worker (`diff-worker.mjs`). `diff-engine.mjs` wraps the pinned jsdiff array engine, bundled by `npm run build --prefix browser` into `browser/vendor/diff.mjs`. CI installs from the browser lockfile, rebuilds that bundle, runs utility/diff tests and removes browser build dependencies before artifact upload. The CSP permits same-origin workers while blocking network connections. Input edits, Clear, cancellation and navigation dispose of pending workers; generation tokens prevent stale output. See `browser/README.md` for size/time limits and optional browser lifecycle tests.

Large-file mode uses separate `file-diff-engine.mjs`, `file-diff-worker.mjs`, `file-diff-client.mjs` and `file-diff-view.mjs` modules. The worker reads UTF-8 files in chunks, retains decoded lines/segments and responds to bounded row-range and export requests. The main thread receives a summary and visible rows only. Paging prevents excessive CSS scroll height. Input changes and lifecycle events terminate persistent result workers. File size, line count, processing time and preview lengths are bounded; see the browser README for their values and memory tradeoffs.

## Local browser investigation tools

The standalone `transfer/` page is homepage slot 1 and uses WebRTC for peer-to-peer files. Automatic pairing uses an expiring single-use room capability in the URL fragment and bounded HTTPS exchange through signal.d0xd.com; full offer/reply codes remain an advanced fallback. `signalling.mjs` handles the browser contract and lifecycle; the separately deployed dependency-free Node.js 22+ service in `transfer/signalling/` stores only temporary SDP/capability metadata, enforces roles/limits and optionally issues coturn REST credentials from a private server secret. Deployment commands, systemd and Caddy templates live there. The static page does not install or deploy that service. `protocol.mjs` validates version-3 messages, fragmented approved batch manifests and safe byte counts; `peer.mjs` owns the reliable channel, approval, 4 MiB credit window, bounded disconnect recovery and lifecycle. `connection-status.mjs` allowlists diagnostic metadata without addresses, credentials or file data. `receive-sink.mjs` provides capped memory and native writable sinks. `temporary-storage.mjs` reuses native batching for Firefox OPFS files, with quota preflight, per-file Web Locks, file-backed download results and bounded orphan cleanup confined to an owned namespace. `app.mjs` feature-detects destination-picker versus temporary-file receiving, displays quota, and requests persistent storage only on an explicit click. Asset revision 8 preserves wire protocol 3; both browsers must refresh and create new invites. `batch.mjs` creates collision-safe manifests and new batch subfolders; `ice-config.mjs` builds native ICE configuration from session-only credentials. Public STUN defaults on and can be disabled; optional TURN URLs default to turn.d0xd.com:3478, with explicit credential entry and a relay-only test mode. The default UI creates a link on file selection/drop and offers the selection on channel readiness, while receiver file approval stays mandatory. Advanced holds optional identity comparison and a strict pre-connection comparison policy; app transport authorization and actual manual identity comparison are separate states. `rate.mjs` computes bounded rolling payload speed and per-file ETA without telemetry; final save is a distinct phase. Batch results remain individually saveable/discardable and memory is capped across the whole batch. See `transfer/README.md` for privacy, compatibility, cleanup limits and native Chromium/Firefox tests. Files are served directly without a production dependency or assembler.

`forensics/` serves HAR, Windows Shell Link and binary strings/carving tools. `har.mjs`, `lnk.mjs` and `binary.mjs` are pure bounded readers, called by a disposable module worker. `app.mjs` owns local file selection, redacted HAR presentation/export, paginated tables, selection and explicit byte-range downloads; input content never becomes active markup or network requests. There is no build step or runtime dependency. CI runs `tests/Test-Forensics.mjs`; optional Chromium coverage is `tests/Test-ForensicsUI.cjs`. Parsing/extraction coverage and caps are documented in `forensics/README.md`.

## Local SQLite viewer

`sqlite/snapshot.mjs` validates SQLite headers and reconstructs committed WAL frames into a private standalone copy. `engine.mjs` uses the official pinned SQLite engine with a read-only deserialised database, authorizer, defensive/untrusted-schema settings and statement-readonly checks. `worker.mjs` owns native state, hashes and bounded BLOB retention; `app.mjs` owns UI state, exports and worker cancellation/reopening. `browser/build.mjs` copies the unchanged official ESM/WASM to `sqlite/vendor/`. CI runs `tests/Test-Sqlite.mjs`; optional browser checks use `tests/Test-SqliteUI.cjs`. See `sqlite/README.md` for limits and provenance.

## EML investigation enrichment

`eml/investigation.mjs` adds bounded inline-forward extraction, Unicode-name inspection, grouped reference comparisons, typed observed indicators and defanged summary/export formatting to the passive MIME report. `parser.mjs` supplies decoded evidence and stable header/MIME IDs; Received IP extraction inspects only connecting from clauses. The UI uses text nodes and evidence buttons to switch to the exact header or MIME representation. The module is included in the opt-in application-only offline allowlist/version hash. Synthetic tests live in `Test-EmlInvestigation.mjs` and `Test-EmlInvestigationUI.cjs`; no client messages are repository fixtures.

The standalone `/s1-query/` browser tool imports its canonical preset catalog from `s1-query/catalog.mjs`. `engine.mjs` validates/quotes parameters and builds read-only S1QL/PowerQuery text; `app.mjs` renders parameter fields and live preview/copy controls. Its CSP disables network connections; it has no token handling, API client, persistence or execution. CLI `/s1` exposes raw EDR export with an optional bounded preview, plus inventory and active-threat snapshot exports; standalone status/query browsing menus are retired. The download/execution template is a PowerQuery-only read correlation; device filters are applied to both inputs of its SQL inner join and its output retains event IDs/timestamps. Other new presets use validated optional filters and explicit candidate/coverage notes. `Test-S1QueryBuilder.mjs` validates all 34 templates and escaping; `Test-S1QueryBuilderUI.cjs` exercises the browser workflow.

The `/sql-query/` browser tool reuses the SentinelOne builder layout/styles with T-SQL-specific parameter escaping and metadata. Its canonical registry and unchanged SQL files live in `sql-query/sql/`; `tests/Sync-SqlSnippets.ps1` emits a deterministic static catalog. `engine.mjs` handles bracketed identifiers, Unicode literals and validated numeric/enum values; `app.mjs` renders preview/copy controls and modification warnings. No credentials, connection, persistence or SQL execution are implemented, and CSP disables network connections. `Test-SqlQueryBuilder.mjs` replaces the retired CLI snippet tests, preserving catalog/diagnostic/escaping coverage; `Test-SqlQueryBuilderUI.cjs` covers browser behavior. Homepage slots 9 and 10 are SQL Server queries and SentinelOne queries.

The infected-machine SentinelOne category adds ten evidence pivots: UID-aware IIS relationships, source-attributed file/module activity, storyline network activity, escaped web-root directory searches, persistence/credential/lateral candidates, scoped agent-identity prevalence and an explicit-device post-containment event-time pivot. Optional filters and native status/relationship distinctions remain visible; no recursive process-tree reconstruction or verified containment/security verdict is inferred. Prevalence uses a static group-by-UUID pipeline before overall_count(), with newest recorded endpoint names.

`BulkExport.ps1` reuses SDL query ownership/polling and raw plan validation but streams a standard JSON array to a CreateNew file with a companion manifest. It keeps only one event page, the previous page cursor set and hashed page-boundary cursors; no full event dataset is cached. An empty cursor page, matching resolved range, closed output and no uncertainty are required for Complete. Interactive limits remain unchanged; bulk range/runtime/page size are separately bounded. See `s1/BULK-EXPORT.md`.

S1 schema-2 raw export manifests support confirmed continuation into numbered, non-overwriting parts. `Resume.ps1` reconstructs and fingerprints the original plan, validates every prior part/manifest and uses a lazily compiled built-in .NET JSON scanner (8 MiB per-record bound, 64 KiB input buffer, bounded cursor tail) to avoid loading the dataset into PowerShell. Legacy files require explicit integrity-uncertainty acceptance. The latest part manifest describes the collection; resume launches a fresh owned query using an event cursor rather than reviving a server query job. See `s1/RESUME.md`.
