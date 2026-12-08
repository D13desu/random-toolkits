# M365 Toolkit changes

## 0.7.0

- Add isolated, confirmed changes: move one Deleted Items email to Inbox, disable a forwarding inbox rule, and revoke user sign-in sessions.
- Require typed target confirmation, fresh state, a pre-written local audit record, scoped write authentication and post-action verification. Existing investigation sessions keep their connections.
- Distinguish read-only views from CHANGES SYSTEM screens.

## 0.5.0

- Fix record-browser overflow that caused duplicated rows and misplaced arrow-selection highlights in the tenant forwarding report.
- Budget header/footer/navigation/input rows, avoid scrolling during highlight repaint, redraw record layouts after resizing, and use typed input when cursor coordinates are unsafe.
- Centralize release version in `VERSION` and synchronize banner, launcher/cache path and README during build. The prior 0.4.0 label had remained hardcoded despite the health/public-status and tenant-forwarding additions already shipped.
