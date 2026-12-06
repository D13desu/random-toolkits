const $ = (id) => document.getElementById(id);
let worker = null,
  timer,
  sequence = 0,
  pending = null,
  opened = null,
  result = null,
  mode = "browse",
  offset = 0,
  page = 0,
  cell = null;
function busy(value) {
  for (const id of [
    "open",
    "browse",
    "count",
    "run",
    "previous",
    "next",
    "blob",
    "csv",
    "json",
  ])
    $(id).disabled = value;
  $("cancel").hidden = !value;
  if (!value && result) {
    $("previous").disabled = mode === "browse" ? offset === 0 : page === 0;
    $("next").disabled =
      mode === "browse"
        ? !result.hasNext
        : (page + 1) * 100 >= result.rows.length;
    $("blob").disabled = !cell?.downloadable;
  }
}
function stop() {
  clearTimeout(timer);
  worker?.terminate();
  worker = null;
  pending = null;
  busy(false);
}
function clearResults() {
  result = null;
  cell = null;
  $("results").hidden = true;
  $("columns").replaceChildren();
  $("rows").replaceChildren();
  $("detail").textContent = "";
  $("blob").hidden = true;
}
function reset() {
  stop();
  opened = null;
  clearResults();
  $("database").hidden = true;
  for (const id of ["source", "warnings", "object", "sort"])
    $(id).replaceChildren();
  $("schema").textContent = $("row-count").textContent = "";
}
function clear() {
  reset();
  $("file").value = $("wal").value = $("sql").value = $("filter").value = "";
  $("status").textContent = "Database cleared.";
}
$("clear").onclick = clear;
for (const id of ["file", "wal"])
  $(id).onchange = () => {
    reset();
    $("status").textContent = "Files selected. Open locally to continue.";
  };
function request(action, data = {}) {
  if (!worker) return;
  clearTimeout(timer);
  const id = ++sequence;
  pending = { id, action };
  busy(true);
  $("status").textContent =
    action === "open"
      ? "Opening a read-only in-memory snapshot…"
      : action === "blob"
        ? "Preparing BLOB bytes…"
        : "Running read-only SQL…";
  timer = setTimeout(() => cancel(true), 45000);
  worker.postMessage({ id, action, ...data });
}
function open(restoredMessage = "") {
  reset();
  const file = $("file").files[0],
    wal = $("wal").files[0] || null;
  if (!file) {
    $("status").textContent = "Choose a SQLite database first.";
    return;
  }
  if (file.size + (wal?.size || 0) > 100 * 1024 * 1024) {
    $("status").textContent = "Database and WAL together exceed 100 MiB.";
    return;
  }
  worker = new Worker("./worker.mjs", { type: "module" });
  worker.onmessage = ({ data }) => {
    if (data.id !== pending?.id) return;
    clearTimeout(timer);
    pending = null;
    busy(false);
    if (data.error) {
      if (data.action === "open") {
        stop();
        $("database").hidden = true;
      } else if (["query", "browse"].includes(data.action)) clearResults();
      $("status").textContent = data.error;
      return;
    }
    if (data.action === "open") {
      opened = data.result;
      renderOpen();
      $("status").textContent =
        restoredMessage ||
        "Database opened read-only. Choose a table or run SQL.";
    } else if (data.action === "browse" || data.action === "query") {
      result = data.result;
      mode = data.action;
      page = 0;
      cell = null;
      renderResult();
      $("status").textContent = "Read-only query complete.";
    } else if (data.action === "count") {
      $("row-count").textContent = `${data.result.count} rows`;
      $("status").textContent = "Row count complete.";
    } else if (data.action === "blob") {
      download(
        new Blob([data.result.bytes], { type: "application/octet-stream" }),
        "sqlite-blob.bin",
      );
      $("status").textContent = "BLOB download prepared.";
    }
  };
  worker.onerror = () => {
    stop();
    opened = null;
    $("database").hidden = true;
    clearResults();
    $("status").textContent =
      "Database worker failed. Open the database again to continue.";
  };
  request("open", { file, wal });
}
function cancel(timed = false) {
  const action = pending?.action;
  stop();
  clearResults();
  const message = timed
    ? "Query exceeded 45 seconds. A fresh read-only snapshot was restored."
    : "Query cancelled. A fresh read-only snapshot was restored.";
  if (action && action !== "open") open(message);
  else {
    reset();
    $("status").textContent = timed
      ? "Opening exceeded 45 seconds and was stopped."
      : "Opening cancelled.";
  }
}
$("cancel").onclick = () => cancel();
$("open").onclick = () => open();
function facts(object) {
  const fragment = document.createDocumentFragment();
  for (const [key, value] of Object.entries(object)) {
    const dt = document.createElement("dt"),
      dd = document.createElement("dd");
    dt.textContent = key;
    dd.textContent = String(value);
    fragment.append(dt, dd);
  }
  $("source").replaceChildren(fragment);
}
function renderOpen() {
  $("database").hidden = false;
  facts({
    File: opened.source.name,
    Bytes: opened.source.size,
    "SHA-256": opened.source.sha256,
    "SQLite engine": opened.version,
    "Snapshot pages": opened.info.snapshotBytes / opened.info.pageSize,
    "Page size": opened.info.pageSize,
    ...(opened.source.wal
      ? {
          "WAL file": opened.source.wal.name,
          "WAL SHA-256": opened.source.wal.sha256,
          "Committed WAL frames": opened.info.committedFrames,
        }
      : {}),
  });
  $("warnings").replaceChildren(
    ...opened.warnings.map((value) => {
      const li = document.createElement("li");
      li.textContent = value;
      return li;
    }),
  );
  $("object").replaceChildren(
    ...opened.schema.map((o) => new Option(`${o.name} · ${o.type}`, o.name)),
  );
  $("sql").value =
    $("sql").value || "SELECT name, type FROM sqlite_schema ORDER BY name;";
  $("sort").replaceChildren(new Option("Default order", ""));
  $("schema").textContent =
    opened.schema.find((o) => o.name === $("object").value)?.sql ||
    "No tables or views.";
}
function browse(newOffset = 0) {
  if (!opened) return;
  offset = newOffset;
  request("browse", {
    options: {
      name: $("object").value,
      filter: $("filter").value,
      column: $("sort").value,
      direction: $("direction").value,
      offset,
    },
  });
}
$("browse").onclick = () => browse();
$("object").onchange = () => {
  $("row-count").textContent = "";
  $("sort").replaceChildren(new Option("Default order", ""));
  browse();
};
$("count").onclick = () => request("count", { name: $("object").value });
$("run").onclick = () => {
  clearResults();
  request("query", { sql: $("sql").value });
};
function display(value) {
  if (value.type === "blob") return `BLOB · ${value.bytes} bytes`;
  if (value.type === "null") return "NULL";
  return String(value.value) + (value.truncated ? " … [truncated]" : "");
}
function renderResult() {
  $("results").hidden = false;
  $("blob").hidden = true;
  $("detail").textContent =
    "Select a cell for its full retained value or BLOB hex preview.";
  $("result-info").textContent =
    `${result.rows.length} loaded rows${result.limited ? " · result limit reached; refine the SQL" : ""}. ${result.notes.join(" ")}`;
  if (mode === "browse") {
    const selected = $("sort").value;
    $("sort").replaceChildren(
      new Option("Default order", ""),
      ...result.columns.map((name) => new Option(name, name)),
    );
    $("sort").value = selected;
    $("schema").textContent =
      (opened.schema.find((o) => o.name === $("object").value)?.sql || "") +
      "\n\n" +
      JSON.stringify(
        Object.fromEntries(
          Object.entries(result.metadata).map(([key, data]) => [
            key,
            data.rows.map((row) =>
              Object.fromEntries(
                data.columns.map((name, i) => [name, row[i].value ?? null]),
              ),
            ),
          ]),
        ),
        null,
        2,
      );
  }
  renderRows();
}
function renderRows() {
  const row = document.createElement("tr");
  for (const name of result.columns) {
    const th = document.createElement("th");
    th.textContent = name;
    row.append(th);
  }
  $("columns").replaceChildren(row);
  const fragment = document.createDocumentFragment();
  const start = mode === "query" ? page * 100 : 0,
    end = Math.min(result.rows.length, start + 100);
  for (let r = start; r < end; r++) {
    const tr = document.createElement("tr");
    result.rows[r].forEach((value, c) => {
      const td = document.createElement("td"),
        button = document.createElement("button");
      button.type = "button";
      button.textContent = display(value).slice(0, 240);
      button.onclick = () => {
        cell = { r, c, ...value };
        const { token, ...shown } = value;
        $("detail").textContent = JSON.stringify(
          {
            column: result.columns[c],
            row: (mode === "browse" ? offset : 0) + r + 1,
            ...shown,
          },
          null,
          2,
        );
        $("blob").hidden = value.type !== "blob";
        $("blob").disabled = !value.downloadable;
        if (value.type === "blob" && !value.downloadable)
          $("detail").textContent +=
            "\n\nBLOB is not retained for download: per-cell or result memory limit reached.";
      };
      td.append(button);
      tr.append(td);
    });
    fragment.append(tr);
  }
  $("rows").replaceChildren(fragment);
  $("page").textContent =
    mode === "browse"
      ? `Rows ${result.rows.length ? offset + 1 : 0}–${offset + result.rows.length} · browse page ${Math.floor(offset / 100) + 1}`
      : `Page ${page + 1} / ${Math.max(1, Math.ceil(result.rows.length / 100))}`;
  $("previous").disabled = mode === "browse" ? offset === 0 : page === 0;
  $("next").disabled =
    mode === "browse"
      ? !result.hasNext
      : (page + 1) * 100 >= result.rows.length;
}
$("previous").onclick = () => {
  if (mode === "browse") browse(Math.max(0, offset - 100));
  else {
    page--;
    renderRows();
  }
};
$("next").onclick = () => {
  if (mode === "browse") browse(offset + 100);
  else {
    page++;
    renderRows();
  }
};
$("blob").onclick = () => {
  if (cell?.downloadable) request("blob", { token: cell.token });
};
function download(blob, name) {
  const url = URL.createObjectURL(blob),
    a = document.createElement("a");
  a.href = url;
  a.download = name;
  a.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}
$("json").onclick = () => {
  if (result)
    download(
      new Blob(
        [
          JSON.stringify(
            {
              source: opened.source,
              sql: result.sql,
              loadedRows: result.rows.length,
              browseOffset: mode === "browse" ? offset : null,
              hasMore: result.hasNext ?? result.limited,
              limited: result.limited,
              notes: result.notes,
              columns: result.columns,
              rows: result.rows,
            },
            null,
            2,
          ),
        ],
        { type: "application/json" },
      ),
      "sqlite-results.json",
    );
};
$("csv").onclick = () => {
  if (!result) return;
  const csv = (value, text = true) => {
    let s = String(value ?? "");
    if (text && $("safe-csv").checked && /^[\t\r\n ]*[=+@-]/.test(s))
      s = "'" + s;
    return '"' + s.replace(/"/g, '""') + '"';
  };
  const lines = [result.columns.map((x) => csv(x)).join(",")];
  for (const row of result.rows)
    lines.push(
      row
        .map((value) =>
          csv(
            value.type === "blob"
              ? `[BLOB ${value.bytes} bytes; hex preview ${value.hexPreview}${value.previewTruncated ? "…" : ""}]`
              : value.value,
            value.type === "text",
          ),
        )
        .join(","),
    );
  download(
    new Blob([lines.join("\r\n")], { type: "text/csv;charset=utf-8" }),
    "sqlite-results.csv",
  );
};
addEventListener("pagehide", clear);
