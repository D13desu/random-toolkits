# M365 Toolkit v0.7.2

Microsoft 365 investigation toolkit with read-only views and a separate, explicitly confirmed Changes menu.

## Added
- [M] Mail flow: message trace V2 (up to 90-day lookback, 10-day query chunks), delivery events, transport rules, connectors and domains.
- [S] Security and quarantine: search, inspect, preview, export EML locally, and inspect policies.
- Unified email investigation combining trace and quarantine metadata.
- JSON and CSV exports in `reports/`. EML exports in `reports/quarantine/`.

## Cautions / limitations
- Requires appropriate Exchange Online / Defender permissions and supported ExchangeOnlineManagement module.
- The quarantine EML export expects an `Eml` Base64 payload; tenant/module variations may require adjustment.
- Message trace result sets reaching 5,000 per 10-day interval may be incomplete; narrow filters.
- Quarantine search is capped at 20,000 raw results, with 60 shown in interactive selector.
- Subject filtering is client-side and is not exhaustive when server result caps are hit.
- Exported EML files are untrusted and may contain malicious attachments. No release/delete actions are provided.
- **Not validated against a live Microsoft 365 tenant or PowerShell parser in this environment.** Test in a nonproduction tenant before operational use.

## Run
In PowerShell 7.4+:

```powershell
irm https://tools.d0xd.com/m365/ | iex
```

Run `Start-M365-Toolkit.cmd` on Windows, or `pwsh -File ./M365-Toolkit.ps1` on PowerShell 7.4+.

## Build and publication

Maintain `Launch-M365.ps1`, `M365-Toolkit.ps1`, and `Menu-Engine.ps1` as the web launcher, toolkit, and interactive-menu sources. Run `../tests/Sync-M365.ps1` after local edits, or `../tests/Sync-Site.ps1` to assemble every published endpoint. The build parses the menu engine and generated toolkit, injects the toolkit's SHA-256 into the launcher, and copies the launcher byte-for-byte to `m365/index.html`. GitHub Actions performs that build before deploying `main`; the launcher downloads the matching toolkit from the same Pages artifact and refuses to execute it if verification fails.

## v0.4.0 Interactive menus

Navigation menus now support arrow keys plus Enter, number or letter shortcuts, visible multi-digit input, Esc/Backspace/Q to return, semantic highlighting, and incremental repainting of only the changed rows. Plain `Read-Host` selection remains available when raw console input or cursor positioning is unavailable. Authentication, UPN, date, filter, export, and confirmation prompts remain explicit data-entry fields.

Maintain `Menu-Engine.ps1`; `../tests/Sync-M365.ps1` embeds it into the downloadable toolkit before calculating the launcher checksum.

## v0.3.7 Identity Protection

Main menu R: risky users, risk detections and travel-related risk findings. Uses Microsoft Graph v1.0 Identity Protection endpoints and requests IdentityRiskyUser.Read.All and IdentityRiskEvent.Read.All delegated scopes. Requires appropriate Microsoft Entra ID Protection licensing and roles. No automatic geographical distance/speed calculation: travel results are Microsoft-generated detections. Tenant state is not changed. Risk findings are not proof of compromise.

## Microsoft 365 health dashboard

Main menu **H** shows the connected tenant's Microsoft-reported service health across the services returned by Graph (for example Exchange Online, Teams, SharePoint, OneDrive and other Microsoft 365 workloads). It summarizes overall health, lists per-service status, and lets you inspect active incidents/advisories, impact, and Microsoft updates. Use **R** to refresh or **E** to export the timestamped snapshot as JSON to `reports/`.

Requires the delegated Microsoft Graph `ServiceHealth.Read.All` permission with administrator consent and a supported service-health role (for example Service Support Administrator). Existing Graph sessions must disconnect and reconnect through **C** to request the new scope. Authorization errors are reported without changing tenant settings.

This is a point-in-time tenant service-health report, not a public global outage feed, connectivity test, security posture score, or SLA measurement. Missing/unknown service states and failed requests produce an unknown/incomplete overall result, never an all-clear. Successfully fetched services remain visible when the incident request fails. Resolved issues are excluded; unknown status values remain visible. A refresh replaces the prior snapshot.

## Global/public Microsoft 365 status

Main menu **G** (also available inside **H**) reads Microsoft's public RSS feed at <https://status.cloud.microsoft/api/feed/mac> without Graph authentication or tenant permissions. It shows Microsoft-published status, entry publication time, description, source URL and retrieval timestamp, with **R** to refresh and **E** to export JSON.

This feed backs the Microsoft 365 business public status card. It carries selected public announcements, especially widespread incidents or issues preventing access to the admin-center Service health dashboard; it is **not a complete global, per-service outage feed**. An `Available` notice or an empty feed does not prove every Microsoft 365 service is healthy. Entries may include resolved updates. Use **H** for the connected tenant's service health and incidents. Fetch/parse failures are shown explicitly, and refresh never retains old entries after failure.

## Tenant-wide forwarding report

Main menu **F** collects forwarding configuration for every mailbox visible to the connected Exchange Online account, including returned user, shared and resource mailboxes. For example, `user1@example.com -> user2@example.com | Keep local copy: False` means mailbox forwarding is configured to that destination without retaining a local copy. SMTP aliases are listed with their owning mailbox; they do not have independent mailbox forwarding settings.

The report includes primary address, aliases, mailbox type, raw forwarding properties, resolved destination and `DeliverToMailboxAndForward`. When both `ForwardingAddress` and `ForwardingSmtpAddress` are configured, `ForwardingAddress` takes precedence. Unresolved destinations remain visible, with errors; missing properties are unknown rather than reported as no forwarding.

Choose whether to inspect inbox rules as well. This requires one `Get-InboxRule -IncludeHidden` query per mailbox and can take time or fail for mailboxes outside your rule-management permissions. The report retains ForwardTo, RedirectTo and ForwardAsAttachmentTo actions, enabled/disabled state, priority, description and unresolved targets. Conditions, exceptions, rule ordering and validity are not evaluated; an enabled redirect rule does **not** establish that every message is redirected. Skipped and failed rule checks are labelled explicitly, while mailbox forwarding results remain available.

Use **F** to filter by a literal mailbox/address/display name, **A** to toggle all mailboxes/configured forwarding, **E** to export the complete overview plus separate rule-action CSVs, **J** for the full JSON evidence and **R** to refresh. Exports cover the complete collected report, not just the current filter. They contain sensitive addresses and rule descriptions; protect the existing `reports/` directory. No message bodies are read and no Exchange settings are changed.

Requires the existing ExchangeOnlineManagement connection and appropriate Get-Mailbox/Get-Recipient/Get-InboxRule permissions. Results are limited to that account's RBAC visibility; this is not guaranteed tenant-global access. Mail contacts, mail users, distribution-group routing, transport/mail-flow rules and outbound forwarding policies are outside this report. Configuration does not prove successful delivery; a blocked external forward, forwarding chain or other policy may change actual behavior. A mailbox-enumeration error aborts collection; a failed refresh exits rather than presenting old data as current. Physical tenant validation is still required; automated tests mock Exchange calls.

## v0.5.0 — menu layout and release version

`VERSION` is now the source of truth for the toolkit banner, launcher download message, versioned cache/report directory and this release heading. Run `../tests/Sync-M365.ps1` after editing it. The previous `0.4.0` label remained hardcoded through several feature additions; it was not evidence that an older feature set was loaded. Existing reports in the old cache directory remain in place.

Record browsers now budget for the rendered header, action shortcuts, navigation and prompt before choosing page size. Row highlight updates avoid newline scrolling, and resizing requests a fresh record layout. If a terminal is too small or cursor coordinates cannot be trusted, typed number/letter selection is used instead. Only records on the displayed page can be selected.

## v0.6.0 — shared Windows menu engine

M365 now embeds `win/modules/Menu-Engine.ps1`, with M365-specific adapters in `Menu-Engine.ps1`. Categories remember the last selected action. Report lists remember selection, support arrows, Home/End, Page Up/Down and N/P, and offer F filtering when the report has no custom F command. Existing letter shortcuts, report export/refresh commands and plain-console input remain available. Headers distinguish read-only views from CHANGES SYSTEM sessions.

Run `../tests/Sync-M365.ps1` after editing either menu source; changes to the shared engine also require `../tests/Sync-MenuEngine.ps1` to rebuild Windows.

## v0.6.1 — category menu repainting

Arrow and Home/End navigation now updates only the changed category rows in both toolkits. The shared engine redraws the frame after terminal resizing or when cursor positioning is unavailable. Existing keyboard shortcuts and selection memory remain available.

Back controls stay on the main menu. Use Ctrl+C to quit. Backspace cancels a pending menu number rather than editing it.

## Deleted email browsing and EML export

Choose **D** at the main menu. Mail access opens a separate PowerShell process so the existing admin Graph and Exchange connections stay intact. Use **C** to sign in as the affected user (browser or device code). This mail-only session requests delegated `Mail.Read` and `Mail.Read.Shared`, rather than the toolkit's directory/admin scopes. Tenant consent and conditional-access policy still apply. The connected account and target mailbox are displayed. An Exchange sign-in as a user does not grant Graph mail access, and an admin role alone does not grant access to another mailbox. Use another-mailbox mode only with existing delegated mailbox access. No permissions are granted by the tool. Back returns to the parent toolkit; Ctrl+C retains normal toolkit interruption behavior.

Browse Deleted Items or Recoverable Items → Deletions. These Graph folders do not include Purges, hold-only data, expired retention or permanently removed items; use an authorized Purview/eDiscovery workflow for those. Missing/unavailable folders and permission failures are shown explicitly. No mail is restored, moved, purged or modified.

Up to 500 direct-folder messages are loaded, newest **last-modified** first; child folders are not traversed. Received/modified times are not reliable deletion times. The record browser supports filtering loaded records, metadata, body previews and per-message EML export. Export loaded metadata JSON or explicitly batch-export the first 100 loaded messages. Incomplete enumeration, pagination failures and result caps remain visible in the metadata report.

EML exports preserve the MIME bytes returned by Graph (up to 50 MiB per message), with unique filenames and a JSON sidecar containing mailbox/folder, message metadata, export time and SHA-256. These bytes are not asserted to be the original transport bytes. Messages moved/deleted since enumeration may fail export; refresh and retry. Existing evidence files are not overwritten. Exports stay in the local reports directory and may be inspected with the browser Email analyser. Nothing is uploaded to the workbench website.

References: [Graph mail folders](https://learn.microsoft.com/graph/api/resources/mailfolder), [list messages](https://learn.microsoft.com/graph/api/user-list-messages), [MIME export](https://learn.microsoft.com/graph/outlook-get-mime-message).

## Confirmed changes (W)

The Changes menu runs each operation in an isolated PowerShell process. Investigation sessions retain their existing permissions and connections. No live mutation occurs until the operator reviews tenant, actor, target, current state and proposed change, then types the complete displayed `CHANGE <target>` phrase. Blank input, Q, B or any nonmatching response cancels. Before applying, the tool re-reads the target and aborts if the preview has changed. A writable local audit file is required before mutation. Audit records include actor/tenant, target, plan, before/after evidence and outcome. Failures after submission are labelled OutcomeUncertain: review the service state and audit rather than blindly retrying. Audit files may contain sensitive mailbox/account information.

- **Restore one email:** sign in as the affected mailbox user with delegated `Mail.ReadWrite`. Select a message directly in Deleted Items and move it to Inbox. Verify the destination folder by reading the new message ID. Original folder reconstruction, Recoverable Deletions/Purges and retention-only recovery are excluded. Export EML first from D when needed. This process requests no directory/admin scopes.
- **Forwarding-rule writes are unavailable in 0.7.1:** Microsoft documents that `Disable-InboxRule` can remove unrelated client-side Outlook rules. The menu and direct `-ChangeSession Forwarding` path are blocked before Exchange authentication, and direct function invocation throws before any mailbox query or mutation. There is no runtime override. The retained implementation uses `-Confirm:$true`; native Exchange confirmation must not be suppressed. Read-only forwarding/rule views and deleted-mail search remain available. Re-enablement requires a separately reviewed change after the disposable-mailbox validation below. [Microsoft documentation](https://learn.microsoft.com/powershell/module/exchangepowershell/disable-inboxrule#description).

- **Revoke sign-in sessions:** sign in with delegated `User.Read.All` and `User.RevokeSessions.All` plus an appropriate Entra role for the target. Resolve the user and revoke via immutable ID. Verification requires API acknowledgement and an advancing `signInSessionsValidFromDateTime`; delayed/missing timestamp evidence is NotVerified. Refresh-token/session invalidation can take time, and existing access tokens may survive until expiry. This does not block sign-in or reset credentials.

Every operation remains subject to tenant consent, RBAC, conditional access and service availability. Tests use mocked services; no live tenant write is part of development verification.

### Forwarding-rule release gate — live validation NOT completed

Use a disposable mailbox only, with no client data. Record tenant, actor, Outlook/Exchange versions and initial rule inventory. Create one enabled forwarding rule plus a separate working client-only Outlook rule; capture both in Outlook and export/back up the rules. On a test-only build, verify the specific unrelated-rule-loss warning appears before typed target confirmation, then verify the native Exchange prompt is displayed. Declining either confirmation must leave both rules intact. If the native prompt cannot be shown, keep the production action blocked.

Only then test accepting both prompts in the disposable mailbox. Confirm the selected forwarding rule is disabled and retained, and verify in Outlook that the unrelated client-only rule remains present, enabled and still works after restarting Outlook and triggering it. Record the before/after evidence and audit outcome. If the client-only rule is removed, altered or stops working, do not enable this action. Mock tests do not satisfy this release gate. No disposable-mailbox test has been performed for 0.7.1.
