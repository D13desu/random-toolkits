# SQL template sources

This directory is the source of truth for the **browser SQL Server query builder**. It contains the same 35 T-SQL templates formerly embedded into the Windows Toolkit. The page never executes SQL or loads PowerShell.

- `snippets.ps1`: metadata, categories, parameter definitions and SQL paths.
- `users/`, `health/`, `performance/`, `maintenance/`, `connections/`, `troubleshooting/`: SQL source files.
- `tests/Sync-SqlSnippets.ps1`: validates the registry/files and generates `sql-query/catalog.mjs`, independently of Windows toolkit assembly.

To add a template, create `<category>/<id>.sql` and declare its metadata in `snippets.ps1`. Provide a unique kebab-case Id, Title, Category, Description, Type (`READ-ONLY` or `MODIFICATION`), Scope, Permissions, Compatibility, Cost (`Light`, `Moderate`, `Heavy`), optional Microsoft Docs URL, SqlFile and Parameters.

Use bare `{{Name}}` placeholders, for example `USE {{Database}};`, with a matching parameter such as `@{Name='Database';Default='YourDatabase';Kind='Identifier'}`. Do not add brackets or quotes around the placeholder: its Kind supplies them. The supported kinds are Identifier, Literal, Integer, Decimal and Enum. Numbers support Min/Max; Enum requires AllowedValues. Free-form raw substitution is unsupported. Every token and declaration must match.

Run `pwsh -NoProfile -File ./tests/Sync-SqlSnippets.ps1` (or `Sync-Site.ps1`) and update `tests/Test-SqlQueryBuilder.mjs` for new query behavior. The generator rejects duplicate IDs, unknown categories/types, missing metadata, escaping/missing SQL files, orphaned files, malformed tokens and undeclared/unused parameters. Generated catalog ordering and line endings are deterministic.

Use modern supported catalog views/DMVs. State server/database scope explicitly. Keep modification queries labelled, document permissions and compatibility (including SQL Server 2022 DMV permission changes), and preserve raw diagnostic evidence rather than claiming conclusive health from a single result.
