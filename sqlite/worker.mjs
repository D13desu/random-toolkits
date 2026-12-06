import { makeSnapshot, MAX_INPUT } from "./snapshot.mjs";
import { ViewerDatabase } from "./engine.mjs";
let viewer, sqlite;
const hash = async (b) =>
  Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", b)), (v) =>
    v.toString(16).padStart(2, "0"),
  ).join("");
self.onmessage = async ({ data }) => {
  const { id, action } = data;
  try {
    if (action === "open") {
      viewer?.close();
      viewer = null;
      const { file, wal } = data;
      if (file.size + (wal?.size || 0) > MAX_INPUT)
        throw Error("Database and WAL together exceed 100 MiB.");
      const bytes = new Uint8Array(await file.arrayBuffer()),
        walBytes = wal ? new Uint8Array(await wal.arrayBuffer()) : null;
      const snapshot = makeSnapshot(bytes, walBytes);
      if (wal && wal.name.toLowerCase() !== (file.name + "-wal").toLowerCase())
        snapshot.warnings.push(
          "Companion filename does not match database-name-wal; confirm the selected files belong together.",
        );
      if (!sqlite) {
        const { default: init } = await import("./vendor/sqlite3.mjs");
        sqlite = await init({ print: () => {}, printErr: () => {} });
      }
      viewer = new ViewerDatabase(sqlite, snapshot.bytes);
      self.postMessage({
        id,
        action,
        result: {
          version: sqlite.version.libVersion,
          schema: viewer.schema(),
          info: snapshot.info,
          warnings: snapshot.warnings,
          source: {
            name: file.name,
            size: file.size,
            sha256: await hash(bytes),
            wal: wal
              ? { name: wal.name, size: wal.size, sha256: await hash(walBytes) }
              : null,
          },
        },
      });
      return;
    }
    if (!viewer) throw Error("Open a database first.");
    let result;
    if (action === "browse") result = viewer.browse(data.options);
    else if (action === "query") result = viewer.query(data.sql);
    else if (action === "count") result = { count: viewer.count(data.name) };
    else if (action === "blob") {
      const bytes = viewer.blobs.get(data.token);
      if (!bytes)
        throw Error("BLOB is no longer retained. Run the query again.");
      const copy = bytes.slice();
      self.postMessage({ id, action, result: { bytes: copy } }, [copy.buffer]);
      return;
    } else throw Error("Unknown database action.");
    self.postMessage({ id, action, result });
  } catch (error) {
    self.postMessage({ id, action, error: error.message });
  }
};
