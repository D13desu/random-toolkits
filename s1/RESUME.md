# Resume raw EDR exports

In `/s1` 0.5.0, select **2 — Resume raw EDR export from manifest**, then enter the latest `.manifest.json` filename. Keep all collection data and manifests together in the same directory.

1. The toolkit validates the manifest and original plan, then streams through all earlier parts to check strict JSON, event counts, timestamps/order, cursor evidence and stored checksums. Validation is local; it submits no API request.
2. If disconnected, enter the console origin independently and authenticate through the existing connection flow. It must match the saved console. A manifest cannot automatically redirect a token to a new server. Configure/reuse an appropriate SDL service-user token as usual; credentials are never saved in manifests.
3. Review the fixed query, account/device scope, start/end, schema and page size, plus prior count and next destination. Confirm resume explicitly. Declining creates no new files/jobs.
4. A fresh read query continues from the committed **event cursor**, with exclusive paging. Saved server query-job IDs or routing tags are never reused.

`export.json` continues into `export.part002.json`, then `export.part003.json`, each with its own `.manifest.json`. Extensionless originals follow the same convention. Each latest manifest describes all parts, their checksums/counts and the cumulative collection count. Previous data and manifests remain byte-for-byte unchanged. No merge or append operation is performed.

Always choose the latest manifest. If the expected next part or manifest already exists, resume stops instead of overwriting it or silently branching from an older checkpoint. A cancelled/failed zero-record part still records the inherited continuation point, so a later manual retry can continue into the following part. Collections are bounded to 1,000 parts and each manifest to 2 MiB.

## Integrity checks

New schema-2 manifests save the exact plan fingerprint, collection/part identity, SHA-256 and byte count of the closed data file, committed cursor/timestamp/tie order and local/cumulative counts. The current manifest cannot contain its own checksum; its checksum is recorded when it becomes an earlier part. Checksums detect changes against saved metadata; they are not signatures or proof against someone deliberately replacing both data and metadata.

Every source file is checked before resume; hashes are rechecked before submitting the resumed export and again before completion. Validation reads the full prior dataset and can take time on large collections. The scanner uses bounded buffers and one event at a time (maximum 8 MiB/event), exact integer nanosecond timestamps and a bounded cursor tail. It does not load the complete dataset into PowerShell. File/manifest paths must follow the collection naming sequence in the selected directory; arbitrary referenced paths are rejected.

A missing/changed file, inconsistent plan/count/cursor, unclosed JSON, unexplained range evidence or wrong connected console stops the operation. Cursor overlap and normal export range/order checks remain in force across parts. An already cursor-exhausted collection cannot be resumed, even if it has separate completeness warnings.

## Existing schema-1 exports

Earlier exports have no original checksum/checkpoint baseline. The UI explicitly asks whether to accept that uncertainty. Only closed, structurally valid incomplete files with matching counts, timestamp range/order and a recoverable event cursor are accepted. The last cursor is reconstructed from the data, with an initial checksum recorded in the new collection part.

This cannot prove the legacy file was unchanged before import. The collection keeps a legacy-integrity warning and `Complete=false` even after API cursor exhaustion. Missing, unfinished or inconsistent legacy files are refused; they are not repaired automatically.

## Limits and failure behavior

- Scope and time stay fixed; resume does not rerun an expanding relative time interval. No preview broadens or changes the resumed plan.
- Retention, late ingestion, permission changes and the newly connected token's visibility can affect what the API returns. Cursor exhaustion concerns only currently token-visible retained data, not an atomic historical snapshot.
- An expired/rejected cursor stops with a clear partial result. There is no automatic time fallback, query widening or ambiguous-launch replay. A new numbered part may contain an empty array after such a failure; the earlier files remain intact.
- Cooperative cancellation rolls back the current uncommitted page, records its committed count and saves a resumable checkpoint where possible. Process termination, power/storage failures or a host that exits on SIGINT can prevent finalization/checksum creation; such files are not treated as resumable.
- Existing approximate-count, range, integrity and server warnings continue to affect `Complete`. `Events` is the new part count; `CollectionEvents` includes prior parts. Read the latest manifest for coverage and uncertainty.

Synthetic tests cover exact continuation and exhaustion, repeated attempts, checksum/plan/console changes, missing files/path traversal, legacy acceptance, boundary overlap, cancelled resumed parts and declined UI confirmation. They run in Linux and Windows PowerShell 7 CI. Live API cursor lifetime/retention and tenant permissions still require validation on the target console.
