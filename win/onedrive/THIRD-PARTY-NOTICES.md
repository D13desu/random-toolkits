# OneDrive collector attribution

OneDriveCollector.cpp adapts the sync-root discovery convention, current-user SID filtering, `UserSyncRoots` registry lookup and OneDrive COM factory activation approach from **ODSyncUtil**, by **Rodney Viana**:

https://github.com/rodneyviana/ODSyncUtil/tree/fd8f3a6beed46509529aba9415762e4ba6778796

Upstream revision: `fd8f3a6beed46509529aba9415762e4ba6778796`.
Reviewed sources: `ODSyncUtil/SyncRoot.cpp`, `ODSyncUtil/ApiStatus.cpp`, associated headers and architecture documentation.

The upstream MIT license is retained verbatim in LICENSE-ODSyncUtil.txt, including its original placeholder copyright line. The author attribution above comes from the upstream README. This notice and license accompany the CI-built helper.

The toolkit implementation replaces legacy interface declarations with Windows SDK 10.0.26100.0 C++/WinRT interfaces, uses the documented six-value state mapping, and adds bounded current-user inventory, context checks, query-error separation and JSON-lines output. It does not include RapidJSON, upstream executables, compatibility DLL registration, repairs or UI command invocation.

CI compiles the vendored, reviewed source from the exact workflow checkout. The build manifest pins its SHA-256, upstream revision, SDK, helper version and resulting executable SHA-256. No mutable upstream source is fetched by the build or the client. Microsoft C++ build tools follow the GitHub-hosted Windows runner's servicing; they are not byte-for-byte compiler-pinned. `/Brepro` and static CRT reduce variability but do not constitute a reproducible-build certification.
