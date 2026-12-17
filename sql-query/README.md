# SQL Server query builder

Browser Workbench → **8. SQL Server queries**, or **https://tools.d0xd.com/sql-query/**. **9. SentinelOne queries** is next to it.

This browser builder replaces the Windows CLI's SQL Server Snippets menu. All **35 original SQL templates** are retained, organised into Users & Security, Database Health, Performance, Maintenance, Connections & Sessions, and Troubleshooting. It uses the same dark layout as the SentinelOne PowerQuery builder.

Choose a category and query, edit its parameters and review the live SQL preview. **Copy query** writes only the displayed SQL to your clipboard; if clipboard access is unavailable, the text is selected for manual copying. **Reset and clear** restores the initial query and defaults. Nothing is uploaded or saved in browser storage, and no credentials, SQL connection or execution are implemented. The page's CSP has `connect-src 'none'`.

## Parameters and operational context

- Identifiers are wrapped in brackets with `]` doubled; blank names and names longer than 128 UTF-16 code units are rejected.
- String literals use `N'...'` with embedded quotes doubled.
- Integers use exact signed 64-bit arithmetic and declared bounds; decimal values use period notation and exact bounded decimal arithmetic. Enum values must match the declared allowlist. No raw substitution is supported.
- Substitution is a single pass so placeholder-looking text inside an entered name/string remains data. Invalid parameters clear the preview and disable copying instead of leaving stale SQL available.
- Each query retains its type, scope, required permissions, SQL Server compatibility and estimated cost. The existing **Fix orphaned database user** template remains marked **MODIFICATION**, with a prominent warning; it changes state only when you execute it yourself in a SQL client.
- Read-only queries can still consume resources or acquire locks. Review cost and choose the intended instance/database in SSMS, Azure Data Studio or your SQL client before running. DBCC CHECKDB remains a resource-intensive consistency check without REPAIR options.

The library includes the oldest active transaction inspector (including idle/internal transactions), session input buffer inspector (last submitted command versus current statement), and transaction log reuse diagnostics (usage, VLF, backup, transaction and replica evidence). SQL text and its original diagnostic limitations are preserved. No live SQL Server testing was performed for this UI migration.

The Windows Toolkit is now v0.35.1. SQL is removed from its menu; File and content search, File lock finder and Recent changes timeline move to options 17, 18 and 19. Their diagnostic behavior is unchanged. The `/s1` CLI keeps Event Search and JSON/CSV exports.

## Maintenance and validation

[sql/snippets.ps1](sql/snippets.ps1) and the per-query `.sql` files are authoritative. `tests/Sync-SqlSnippets.ps1` validates metadata, categories/types, file paths and parameter declarations and produces `catalog.mjs`. The complete `Sync-Site.ps1` runs it independently of Windows assembly. The browser uses only static JS/CSS/HTML; PowerShell is needed to regenerate the catalog, not to use the page.

Run `node --test tests/Test-SqlQueryBuilder.mjs`. It covers every query, source/catalog parity, identifier/literal/numeric/enum escaping, injection rejection, precision, preserved diagnostic guards, homepage order and removal from the Windows CLI. `tests/Test-SqlQueryBuilderUI.cjs` tests live editing, modification labels, metadata, copy/fallback, invalid-input clearing, DOM safety, reset, no external requests/storage and desktop/mobile layout with Playwright/Chromium. Set `SQL_QUERY_SCREENSHOT_DIR` to save screenshots. Windows file-search/timeline and menu regression checks cover the renumbered CLI entries.
