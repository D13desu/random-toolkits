import { test } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import init from "../browser/node_modules/@sqlite.org/sqlite-wasm/dist/node.mjs";
import { ViewerDatabase } from "../sqlite/engine.mjs";
import { makeSnapshot } from "../sqlite/snapshot.mjs";
import { populateSample } from "./fixtures/sqlite-sample.mjs";
const sqlite = await init(),
  bytes = populateSample(sqlite);
function viewer() {
  return new ViewerDatabase(sqlite, makeSnapshot(bytes).bytes);
}
test("Read-only browsing, pagination, bound filtering, quoted identifiers and metadata", () => {
  const v = viewer();
  try {
    assert.ok(v.schema().some((x) => x.type === "view"));
    let r = v.browse({ name: "items", column: "id" });
    assert.equal(r.rows.length, 100);
    assert.equal(r.hasNext, true);
    assert.equal(r.rows[0][0].value, "1");
    assert.equal(r.metadata.indexes.rows[0][1].value, "idx_items_name");
    r = v.browse({ name: "items", column: "id", offset: 200 });
    assert.equal(r.rows.length, 6);
    assert.equal(r.hasNext, false);
    assert.equal(r.rows.at(-1)[0].value, "9223372036854775807");
    assert.equal(v.count("items"), "206");
    assert.equal(
      v.browse({ name: "items", filter: "item-123" }).rows.length,
      1,
    );
    assert.equal(
      v.browse({ name: "items", filter: "' OR 1=1 --" }).rows.length,
      0,
    );
    assert.equal(
      v.browse({ name: 'odd"table', column: 'odd"column' }).rows[0][0].value,
      "quoted name",
    );
  } finally {
    v.close();
  }
});
test("SQLite authorizer and readonly statements reject writes, attach, PRAGMAs and multiple statements", () => {
  const v = viewer();
  try {
    for (const sql of [
      "DELETE FROM items",
      "UPDATE items SET name=1",
      "CREATE TABLE test(x)",
      "DROP TABLE items",
      "PRAGMA query_only=OFF",
      "PRAGMA writable_schema=ON",
      "ATTACH ':memory:' AS other",
      "VACUUM INTO 'out.db'",
      "SELECT load_extension('x')",
      "SELECT 1; SELECT 2",
      "WITH t AS (SELECT 1) DELETE FROM items",
    ])
      assert.throws(() => v.query(sql), undefined, sql);
    assert.equal(v.count("items"), "206");
    assert.equal(
      v.query(
        "/* comment */ WITH t AS (SELECT 7 AS x) SELECT x FROM t; -- trailing",
      ).rows[0][0].value,
      "7",
    );
    assert.equal(v.query("EXPLAIN SELECT 1").columns[0], "addr");
  } finally {
    v.close();
  }
});
test("Exact integers, NULL, BLOB download retention and bounded text/results", () => {
  const v = viewer();
  try {
    const r = v.query(
      "SELECT 9223372036854775807 AS x,NULL AS n,x'0001FF' AS b",
    );
    assert.equal(r.rows[0][0].value, "9223372036854775807");
    assert.equal(r.rows[0][1].type, "null");
    assert.equal(r.rows[0][2].hexPreview, "0001ff");
    assert.deepEqual(
      v.blobs.get(r.rows[0][2].token),
      new Uint8Array([0, 1, 255]),
    );
    const text = v.query("SELECT printf('%070000d',1) AS text").rows[0][0];
    assert.equal(text.truncated, true);
    assert.equal(text.value.length, 65536);
    const capped = v.query(
      "WITH RECURSIVE t(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM t WHERE x<12000) SELECT x FROM t",
    );
    assert.equal(capped.rows.length, 10000);
    assert.equal(capped.limited, true);
  } finally {
    v.close();
  }
});
test("Native SQLite WAL recovers committed transactions without modifying inputs", async () => {
  const db = new Uint8Array(
      await readFile(new URL("./fixtures/sqlite/snapshot.db", import.meta.url)),
    ),
    wal = new Uint8Array(
      await readFile(
        new URL("./fixtures/sqlite/snapshot.db-wal", import.meta.url),
      ),
    ),
    before = db.slice(),
    beforeWal = wal.slice();
  const base = makeSnapshot(db),
    recovered = makeSnapshot(db, wal);
  const v = new ViewerDatabase(sqlite, base.bytes),
    w = new ViewerDatabase(sqlite, recovered.bytes);
  try {
    assert.equal(v.count("events"), "1");
    assert.equal(w.count("events"), "3");
    assert.equal(recovered.info.committedFrames, 2);
    assert.equal(recovered.info.ignoredTailBytes, 0);
    assert.deepEqual(db, before);
    assert.deepEqual(wal, beforeWal);
  } finally {
    v.close();
    w.close();
  }
});
test("Bad WAL checksum, mismatched page size, incomplete tail and wrong database are explicit", async () => {
  const db = new Uint8Array(
      await readFile(new URL("./fixtures/sqlite/snapshot.db", import.meta.url)),
    ),
    wal = new Uint8Array(
      await readFile(
        new URL("./fixtures/sqlite/snapshot.db-wal", import.meta.url),
      ),
    );
  let bad = wal.slice();
  bad[24] ^= 1;
  assert.throws(() => makeSnapshot(db, bad), /header checksum/);
  bad = wal.slice();
  new DataView(bad.buffer).setUint32(8, 512);
  assert.throws(() => makeSnapshot(db, bad), /page size/);
  bad = wal.slice();
  bad[32 + 24] ^= 1;
  assert.throws(() => makeSnapshot(db, bad), /before any/);
  const truncated = makeSnapshot(db, wal.subarray(0, wal.length - 10));
  const v = new ViewerDatabase(sqlite, truncated.bytes);
  try {
    assert.equal(v.count("events"), "2");
    assert.ok(truncated.info.ignoredTailBytes > 0);
  } finally {
    v.close();
  }
  assert.throws(() => makeSnapshot(bytes, wal), /not in WAL/);
  assert.throws(() => makeSnapshot(new Uint8Array(100)), /unencrypted/);
});
test("Bundled WASM matches pinned official engine", async () => {
  assert.equal(sqlite.version.libVersion, "3.54.1");
  assert.deepEqual(
    await readFile(new URL("../sqlite/vendor/sqlite3.wasm", import.meta.url)),
    await readFile(
      new URL(
        "../browser/node_modules/@sqlite.org/sqlite-wasm/dist/sqlite3.wasm",
        import.meta.url,
      ),
    ),
  );
});
