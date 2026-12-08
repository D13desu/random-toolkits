# M365 Toolkit changes

## 0.7.3

- Remove H/G health entries from the main menu and separate numbered investigations from letter shortcuts with a nonselectable blank line, accounting for it in terminal row budgets.

## 0.7.2

- Retain Microsoft Graph, Exchange Online and target-user summaries in the main arrow-menu header after screen redraws, without repeating service checks for each arrow movement.

## 0.7.1

- Block forwarding-rule write actions through menu, direct session and function entry until disposable-mailbox validation is completed. Disable-InboxRule can remove unrelated client-side Outlook rules.
- Preserve native Exchange confirmation explicitly in the retained implementation, document the side effect and validation criteria, and add regression checks.

## 0.7.0

- Add isolated, confirmed changes: move one Deleted Items email to Inbox, disable a forwarding inbox rule, and revoke user sign-in sessions.
- Require typed target confirmation, fresh state, a pre-written local audit record, scoped write authentication and post-action verification. Existing investigation sessions keep their connections.
- Distinguish read-only views from CHANGES SYSTEM screens.

## 0.5.0

- Fix record-browser overflow that caused duplicated rows and misplaced arrow-selection highlights in the tenant forwarding report.
- Budget header/footer/navigation/input rows, avoid scrolling during highlight repaint, redraw record layouts after resizing, and use typed input when cursor coordinates are unsafe.
- Centralize release version in `VERSION` and synchronize banner, launcher/cache path and README during build. The prior 0.4.0 label had remained hardcoded despite the health/public-status and tenant-forwarding additions already shipped.
