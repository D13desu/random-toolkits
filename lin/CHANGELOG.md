# Linux Toolkit changes

## 0.7.1

- Fix arrow navigation overwriting the first menu row: calculate cursor distance after assigning the target row index.
- Verify physical cursor movement for two successive Down presses in the pseudo-terminal tests.

## 0.7.0

- Add Bash arrow-key selection and row-only repainting to the main menu and all submenus, including Synology.
- Retain numeric/letter shortcuts, add Home/End and selection memory, and keep data-entry/confirmation prompts explicit.
- Read keys from `/dev/tty` for `curl | bash`; fall back to typed input for small/dumb terminals or resizing.
- Add pseudo-terminal tests for piped execution, repainting, key handling, terminal restoration and fallback.

## 0.6.0

- Remove the unused Sysinternals-style menu, its module and associated command-line checks.
- Keep the existing menu numbers for Maintenance (12) and Synology (13). General resource, network and service diagnostics remain in their own sections.

## 0.5.0

- Add DSM-only Synology NAS Troubleshooting menu with command compatibility, SMB sessions/handles, ACLs, identity lookup, Office owner-file inspection, shared-folder views, storage, services/packages, system/network views and a guided read-only-file workflow.
- Keep unavailable/version-dependent commands explicit; reuse generic resource helpers; no dependency installation or automatic escalation.
- Add root-gated, same-filesystem Office owner-file quarantine/restore with structured handle checks, no-overwrite moves and private recovery manifests.
- Export curated guided findings to private timestamped text files; raw configuration/logs/owner-file bytes are excluded.
- Add supplied production command-availability fixture, mocked diagnostic coverage and isolated filesystem transaction tests. Native DSM behavior still requires physical NAS validation.
