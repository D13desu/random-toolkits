export const PAGE_ROWS = 100;
export const QUERY_ROWS = 10000;
export const quoteIdentifier = (name) =>
  '"' + String(name).replace(/"/g, '""') + '"';
const MAX_TEXT = 65536,
  MAX_BLOB = 16 * 1024 * 1024,
  MAX_RETAINED = 32 * 1024 * 1024;
export class ViewerDatabase {
  constructor(sqlite, bytes) {
    this.sqlite = sqlite;
    this.blobs = new Map();
    this.db = new sqlite.oo1.DB(":memory:", "c");
    const { capi: c, wasm: w } = sqlite;
    try {
      const pointer = w.alloc(bytes.length);
      w.heap8u().set(bytes, pointer);
      const rc = c.sqlite3_deserialize(
        this.db.pointer,
        "main",
        pointer,
        BigInt(bytes.length),
        BigInt(bytes.length),
        c.SQLITE_DESERIALIZE_FREEONCLOSE | c.SQLITE_DESERIALIZE_READONLY,
      );
      if (rc) {
        w.dealloc(pointer);
        throw Error("SQLite could not open this database snapshot.");
      }
      this.db.exec("PRAGMA trusted_schema=OFF; PRAGMA query_only=ON;");
      c.sqlite3_db_config(this.db.pointer, c.SQLITE_DBCONFIG_DEFENSIVE, 1);
      for (const [name, value] of [
        ["LENGTH", 32 * 1024 * 1024],
        ["SQL_LENGTH", 65536],
        ["COLUMN", 256],
        ["EXPR_DEPTH", 100],
        ["COMPOUND_SELECT", 50],
        ["ATTACHED", 0],
      ])
        c.sqlite3_limit(this.db.pointer, c["SQLITE_LIMIT_" + name], value);
      const readPragmas = new Set([
        "table_info",
        "table_xinfo",
        "index_list",
        "index_xinfo",
        "foreign_key_list",
      ]);
      this.authorizer = (_, action, a, b) => {
        if (
          action === c.SQLITE_SELECT ||
          action === c.SQLITE_READ ||
          action === c.SQLITE_RECURSIVE
        )
          return c.SQLITE_OK;
        if (action === c.SQLITE_FUNCTION)
          return /^(load_extension|readfile|writefile|edit|eval|fts3_tokenizer)$/i.test(
            b || a || "",
          )
            ? c.SQLITE_DENY
            : c.SQLITE_OK;
        if (
          action === c.SQLITE_PRAGMA &&
          readPragmas.has((a || "").toLowerCase())
        )
          return c.SQLITE_OK;
        return c.SQLITE_DENY;
      };
      if (c.sqlite3_set_authorizer(this.db.pointer, this.authorizer, 0) !== 0)
        throw Error("Read-only SQL authorizer could not be installed.");
    } catch (e) {
      this.close();
      throw e;
    }
  }
  close() {
    this.blobs.clear();
    this.db?.close();
    this.db = null;
  }
  prepare(sql) {
    if (
      typeof sql !== "string" ||
      new TextEncoder().encode(sql).length > 65536 ||
      sql.includes("\0")
    )
      throw Error(
        "SQL must be one statement up to 64 KiB, without NUL characters.",
      );
    const { capi: c, wasm: w } = this.sqlite,
      ptr = w.allocCString(sql),
      out = w.alloc(w.ptr.size * 2);
    let statement = 0,
      second = 0;
    try {
      w.pokePtr(out, 0);
      w.pokePtr(out + w.ptr.size, 0);
      let rc = c.sqlite3_prepare_v3(
        this.db.pointer,
        ptr,
        -1,
        0,
        out,
        out + w.ptr.size,
      );
      statement = w.peekPtr(out);
      if (rc) throw Error(c.sqlite3_errmsg(this.db.pointer));
      if (!statement)
        throw Error("Enter a read-only SELECT, WITH or EXPLAIN statement.");
      const tail = w.peekPtr(out + w.ptr.size);
      if (tail && w.cstrToJs(tail).trim()) {
        w.pokePtr(out, 0);
        rc = c.sqlite3_prepare_v3(this.db.pointer, tail, -1, 0, out, 0);
        second = w.peekPtr(out);
        if (rc || second)
          throw Error("Only one read-only SQL statement is allowed.");
      }
      if (!c.sqlite3_stmt_readonly(statement))
        throw Error("Only read-only SQL is allowed.");
      return statement;
    } catch (e) {
      if (statement) c.sqlite3_finalize(statement);
      throw e;
    } finally {
      if (second) c.sqlite3_finalize(second);
      w.dealloc(ptr);
      w.dealloc(out);
    }
  }
  query(sql, bindings = [], limit = QUERY_ROWS, { keepBlobs = true } = {}) {
    const { capi: c, wasm: w } = this.sqlite,
      statement = this.prepare(sql);
    if (keepBlobs) this.blobs.clear();
    let retained = 0,
      budget = 0,
      limited = false;
    const columns = [],
      rows = [];
    try {
      bindings.forEach((value, i) => {
        let rc;
        if (typeof value === "number")
          rc = c.sqlite3_bind_double(statement, i + 1, value);
        else {
          const [pointer, length] = w.allocCString(String(value), true);
          try {
            rc = c.sqlite3_bind_text(
              statement,
              i + 1,
              pointer,
              length,
              c.SQLITE_TRANSIENT,
            );
          } finally {
            w.dealloc(pointer);
          }
        }
        if (rc) throw Error("Could not bind filter value.");
      });
      const n = c.sqlite3_column_count(statement);
      for (let i = 0; i < n; i++)
        columns.push(c.sqlite3_column_name(statement, i));
      let rc;
      while ((rc = c.sqlite3_step(statement)) === c.SQLITE_ROW) {
        if (rows.length >= limit) {
          limited = true;
          break;
        }
        const row = [];
        for (let i = 0; i < n; i++) {
          const type = c.sqlite3_column_type(statement, i);
          let cell;
          if (type === c.SQLITE_NULL) cell = { type: "null", value: null };
          else if (type === c.SQLITE_INTEGER)
            cell = {
              type: "integer",
              value: c.sqlite3_column_int64(statement, i).toString(),
            };
          else if (type === c.SQLITE_FLOAT) {
            const value = c.sqlite3_column_double(statement, i);
            cell = {
              type: "real",
              value: Number.isFinite(value) ? value : String(value),
            };
          } else {
            const size = c.sqlite3_column_bytes(statement, i);
            if (type === c.SQLITE_BLOB) {
              const pointer = w.exports.sqlite3_column_blob(statement, i),
                preview = w
                  .heap8u()
                  .slice(
                    pointer,
                    pointer +
                      Math.min(
                        size,
                        256,
                        Math.max(
                          0,
                          Math.floor((8 * 1024 * 1024 - budget - 96) / 2),
                        ),
                      ),
                  ),
                token = `${rows.length}:${i}`;
              budget += preview.length * 2;
              cell = {
                type: "blob",
                bytes: size,
                hexPreview: Array.from(preview, (b) =>
                  b.toString(16).padStart(2, "0"),
                ).join(""),
                previewTruncated: size > preview.length,
                downloadable: false,
              };
              if (
                keepBlobs &&
                size <= MAX_BLOB &&
                retained + size <= MAX_RETAINED
              ) {
                this.blobs.set(
                  token,
                  w.heap8u().slice(pointer, pointer + size),
                );
                cell.token = token;
                cell.downloadable = true;
                retained += size;
              }
            } else {
              const pointer = w.exports.sqlite3_column_text(statement, i),
                length = Math.min(
                  size,
                  MAX_TEXT,
                  Math.max(0, 8 * 1024 * 1024 - budget - 96),
                );
              cell = {
                type: "text",
                value: new TextDecoder().decode(
                  w.heap8u().subarray(pointer, pointer + length),
                  { stream: length < size },
                ),
                bytes: size,
                truncated: size > length,
              };
              budget += length;
            }
          }
          budget += 96;
          row.push(cell);
        }
        rows.push(row);
        if (budget > 8 * 1024 * 1024) {
          limited = true;
          break;
        }
      }
      if (rc !== c.SQLITE_DONE && rc !== c.SQLITE_ROW)
        throw Error(c.sqlite3_errmsg(this.db.pointer));
      return {
        columns,
        rows,
        limited,
        sql,
        notes: [
          "Integers are exact decimal strings. Text previews stop at 64 KiB per cell. BLOB previews stop at 256 bytes; downloads retain up to 16 MiB per BLOB and 32 MiB per result. Results stop at 10,000 rows or about 8 MiB of display data.",
        ],
      };
    } finally {
      c.sqlite3_finalize(statement);
    }
  }
  schema() {
    const result = this.query(
      "SELECT name,type,sql FROM sqlite_schema WHERE type IN ('table','view') ORDER BY type,name",
      [],
      2000,
      { keepBlobs: false },
    );
    if (result.limited) throw Error("Schema exceeds 2,000 tables/views.");
    return result.rows.map((row) => ({
      name: row[0].value,
      type: row[1].value,
      sql: row[2].value || "",
    }));
  }
  metadata(name) {
    const id = quoteIdentifier(name);
    return {
      columns: this.query(`PRAGMA table_xinfo(${id})`, [], 256, {
        keepBlobs: false,
      }),
      indexes: this.query(`PRAGMA index_list(${id})`, [], 256, {
        keepBlobs: false,
      }),
      foreignKeys: this.query(`PRAGMA foreign_key_list(${id})`, [], 256, {
        keepBlobs: false,
      }),
    };
  }
  browse({ name, filter = "", column = "", direction = "ASC", offset = 0 }) {
    const objects = this.schema();
    if (!objects.some((o) => o.name === name))
      throw Error("Table or view not found.");
    const meta = this.metadata(name),
      names = meta.columns.rows.map((row) => row[1].value);
    if (column && !names.includes(column)) throw Error("Unknown sort column.");
    if (!Number.isSafeInteger(offset) || offset < 0)
      throw Error("Invalid page offset.");
    const bindings = [],
      where = filter
        ? " WHERE " +
          names
            .filter((_, i) => meta.columns.rows[i][6]?.value !== "1")
            .map((n) => {
              bindings.push(filter);
              return `instr(lower(CAST(${quoteIdentifier(n)} AS TEXT)),lower(?))>0`;
            })
            .join(" OR ")
        : "";
    if (filter.length > 4096) throw Error("Filter exceeds 4,096 characters.");
    const sql = `SELECT * FROM ${quoteIdentifier(name)}${where}${column ? ` ORDER BY ${quoteIdentifier(column)} ${direction === "DESC" ? "DESC" : "ASC"}` : ""} LIMIT ${PAGE_ROWS + 1} OFFSET ${offset}`;
    const result = this.query(sql, bindings, PAGE_ROWS + 1);
    result.hasNext = result.rows.length > PAGE_ROWS;
    if (result.hasNext) result.rows.pop();
    return { ...result, offset, metadata: meta };
  }
  count(name) {
    if (!this.schema().some((o) => o.name === name))
      throw Error("Table or view not found.");
    return this.query(
      `SELECT count(*) AS rows FROM ${quoteIdentifier(name)}`,
      [],
      1,
      { keepBlobs: false },
    ).rows[0][0].value;
  }
}
