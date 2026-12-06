export function populateSample(sqlite) {
  const db = new sqlite.oo1.DB(":memory:", "c");
  db.exec(`CREATE TABLE items(id INTEGER PRIMARY KEY, name TEXT, score REAL, data BLOB, note TEXT);
 CREATE INDEX idx_items_name ON items(name);
 CREATE VIEW item_names AS SELECT id,name FROM items;
 CREATE TABLE "odd\"\"table"("odd\"\"column" TEXT);
 INSERT INTO "odd\"\"table" VALUES('quoted name');
 WITH RECURSIVE seq(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM seq WHERE x<205)
 INSERT INTO items SELECT x, 'item-'||printf('%03d',x), x/10.0, x'0001FF', CASE WHEN x=1 THEN '=SUM(1,2)' ELSE NULL END FROM seq;
 INSERT INTO items VALUES(9223372036854775807,'large integer',NULL,x'',NULL);`);
  const bytes = sqlite.capi.sqlite3_js_db_export(db.pointer);
  db.close();
  return bytes;
}
