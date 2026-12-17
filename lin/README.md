# Linux Toolkit v0.9.0

Portable Linux diagnostics and carefully confirmed maintenance actions in one Bash menu.

## Run

Review remote scripts before execution:

```bash
curl -fsSLo Linux-Toolkit.sh https://tools.d0xd.com/lin/
less Linux-Toolkit.sh
bash Linux-Toolkit.sh
```

The concise launcher is:

```bash
curl -fsSL https://tools.d0xd.com/lin/ | bash
```

Menus support Up/Down plus Enter, Home/End, number plus Enter, and letter shortcuts. Escape, Backspace, Q or B returns; at the main menu these keys stay in the toolkit. Only Ctrl+C quits. Backspace cancels any pending menu number. The last selected action is remembered for each menu. Arrow movement repaints only the two changed rows. Small terminals, `TERM=dumb`, and terminals without cursor capabilities use typed selection; after resizing, the current selection also falls back to typed input.

Interactive input is read from `/dev/tty`, so the menu continues to work when the script is piped to Bash. Bash 4 or newer is required.

Interactive terminals use semantic colours for navigation, read-only checks, warnings, errors, and change actions. Set `NO_COLOR=1` or pass `--no-color` for plain output; redirected output is plain automatically.

## Checks

- Combined health summary with explicit thresholds and `OK`, `INFO`, `REVIEW`, `WARNING`, or `UNAVAILABLE` states.
- System identity, OS, kernel, architecture, uptime, and virtualization.
- CPU, memory, and the processes using the most CPU or memory.
- Friendly filesystem capacity, inode, swap, and disk summaries instead of command-shaped output.
- Primary connection, DNS, and listening-service summaries with cautious exposure labels.
- Failed-service counts and concise recent-log context, with basic non-systemd fallbacks.
- Firewall, SSH server, SELinux, and AppArmor status.
- Friendly update counts and package tables from existing APT, DNF/YUM, Zypper, Pacman, or APK metadata.
- Docker and Podman inventory when installed.
- Apache version, service state, syntax validation, enabled sites/modules, and bounded virtual-host details.
- Nginx version, service state, syntax validation, and safe operational directives without full configuration dumps.
- PostgreSQL readiness, clusters, selected effective settings, and database sizes when local authentication is already available.
- Expiry and subject summaries for certificates referenced by Apache, Nginx, or Let's Encrypt.
- Docker/Podman container state, health, published ports, disk use, Compose projects, networks, volumes, and selected-container details including environment values.

Friendly summaries retain access to the underlying evidence. Press `R` from a supported interactive screen or use:

```bash
bash Linux-Toolkit.sh --check storage --raw
bash Linux-Toolkit.sh --check network --raw
bash Linux-Toolkit.sh --check nginx --raw
bash Linux-Toolkit.sh --check containers --raw
```

Run a single read-only check without the menu:

```bash
bash Linux-Toolkit.sh --list
bash Linux-Toolkit.sh --check storage
```

## Storage diagnostics

**4 — Storage summary and diagnostics** includes:

- **Deleted but open files**: scans `/proc/<pid>/fd` for unlinked regular files on the filesystem of the selected directory. Shows PID, command, descriptors, device/inode, logical size and allocated bytes. Deduplicates allocation by device/inode, retaining up to eight owner references per file. Limits: 10 seconds, 50,000 descriptors, 500 unique files. The display reports limits, inaccessible processes and races. This is not a guaranteed reclaimable-space estimate; shared/CoW blocks, namespaces and mmap-only references limit coverage. No descriptor is closed or process restarted.
- **Filesystem usage discrepancy**: shows filesystem byte/inode usage, runs `du -x -s -B1` for the selected directory (up to 20 seconds), then collects deleted-open evidence. For a complete scan of the mount root it shows the observed filesystem-used minus directory-allocation difference, with accounting caveats. A subdirectory is explicitly labelled partial scope. Incomplete scans never produce a complete-tree comparison. Bind mounts on the same device, snapshots, metadata, reserved blocks and permissions can explain differences; no automatic deletion or mount changes occur.

Python 3 is required for these inspectors (standard library only); nothing is installed automatically. GNU-compatible `df`/`du` are used for discrepancy evidence; missing/unsupported commands are labelled unavailable/incomplete. Root gives broader process visibility but the toolkit never invokes sudo. Paths and process names are escaped to prevent terminal control sequences.

Read-only command-line entry points use the root filesystem. The discrepancy check explicitly requested below includes the bounded directory scan:

```bash
bash Linux-Toolkit.sh --check deleted-open
bash Linux-Toolkit.sh --check storage-discrepancy
```

The Python helper is embedded into the generated Bash endpoint, so `curl | bash` needs no extra source files.

### Performance, device health and process investigation

The existing Storage submenu also provides:

| Option | Diagnostic | Dependencies / privilege |
| --- | --- | --- |
| 4 | Storage performance: `iostat -xz 1 3` | `iostat` from **sysstat**; no root gate |
| 5 | Per-process I/O: `pidstat -d 1 5` | `pidstat` from **sysstat**; existing root session |
| 6 | Select a discovered disk and run `smartctl -a <device>` | **smartmontools**, `lsblk` from **util-linux**; existing root session |
| 7 | Prompt for a PID; show `ps -fp`, untruncated arguments and `pstree -asp` | `ps` from **procps** and `pstree` from **psmisc**; visibility depends on permissions |
| 8 | Guided performance → process I/O → selected process/ancestry → optional SMART workflow | Reuses the same diagnostic functions; unavailable steps can be skipped |

Dependencies are checked by command availability, following the toolkit's portable `lin_has` convention. Package names are guidance, not an installed-package database assertion. Nothing is installed or elevated automatically. Root-gated checks use `lin_require_root`; review/download the script and run it in an existing root session when needed. The existing Synology-specific SMART view stays in its DSM context; there are no duplicate new main-menu entries.

Native stdout/stderr is displayed directly, including partial/error output. The performance screen explains CPU `%iowait`, read/write throughput, latency (`r_await`/`w_await` or older `await`), average queue depth (`aqu-sz`/`avgqu-sz`) and `%util`. The first iostat report covers time since boot, followed by two one-second interval reports. High utilisation alone does **not** establish saturation, especially for parallel SSD/NVMe/RAID or virtual storage. Correlate queue, latency, throughput and workload.

The process-I/O view preserves PID/read/write rates and `iodelay`. Delay is measured in clock ticks and depends on kernel delay-accounting support/settings and permissions; missing/zero delay does not prove that no I/O waiting occurred. The current delay-accounting flag and clock-tick rate are read where available, without changing settings. Cached application I/O, short-lived tasks and hidden processes can limit attribution.

SMART selection uses the discovered disk list, excludes partitions/loop devices and revalidates the selected `/dev` block device before the query. The full native report retains health, error counters, attributes and temperature where supported. `smartctl` exit bits are decoded: command/device errors are distinguished from current findings and historical logs. Exit 0 or a passing SMART assessment does **not** conclusively establish health. USB bridges, RAID controllers and virtual disks can hide information or require controller-specific access; no guessed passthrough options are applied. No self-test or feature enable/disable command is run. Read queries can wake sleeping disks and may wait on an unresponsive device; the technician can interrupt them.

PID input accepts only a positive decimal PID within the local kernel range, never options or expressions. `/proc/<pid>/stat` start identity is checked before/between/after native process commands to detect disappearance or PID reuse. If identity cannot be read, investigation stops; missing `pstree` still leaves the collected `ps` evidence visible. Identity checks and ancestry snapshots are not atomic; process names, arguments and parentage can change, and a sampled PID can be reused before inspection. Command lines can contain sensitive arguments. No process is automatically terminated, suspended, reprioritised or restarted.

Two additional non-interactive checks are available:

```bash
bash Linux-Toolkit.sh --check storage-performance
bash Linux-Toolkit.sh --check process-io
```

Both use fixed sample counts; no persistent monitor or package installation is started. Device/PID selection and the guided workflow remain interactive, using `/dev/tty` so the assembled endpoint still works with `curl | bash`.

## Maintenance safety

The maintenance menu can restart one validated, loaded systemd service or clear the detected package-manager download cache. Both operations:

- are labelled `CHANGES SYSTEM`;
- require an existing root session and never invoke `sudo`;
- describe their scope and default to cancellation;
- target only the selected service or detected package cache;
- verify that a restarted service is active afterward.

The toolkit does not change repositories, install packages, modify firewall or SSH settings, reboot, or enable services.

Application-service checks do not dump complete Nginx configuration, TLS private keys, PostgreSQL authentication files, or complete container inspect documents. Selected-container details display environment-variable values. PostgreSQL checks use existing local authentication and never request or store a password.

## Supported environments

The script uses capability detection rather than requiring a specific distribution. Ubuntu/Debian and Fedora/RHEL are the primary targets; openSUSE, Arch, and Alpine package tools are recognized. Features remain visible through warnings when an optional command or service manager is unavailable.

## Development

Maintain the files in `modules/`, then run `../tests/Sync-LinuxToolkit.ps1`. This assembles `Linux-Toolkit.sh` and copies it byte-for-byte to `index.html`. Run `bash ../tests/Test-LinuxToolkit.sh` on Linux before publishing.

## Synology NAS troubleshooting

Main menu **13** opens the DSM module; `--check synology` prints read-only system/command compatibility information. On other Linux systems the DSM submenu reports unavailable and leaves the existing menus unchanged. See [Synology guide](SYNOLOGY.md) for workflows, privilege requirements, quarantine safeguards and validation limits.
