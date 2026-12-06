import { harEntryView, redactUrl } from "./har.mjs";
const $ = (id) => document.getElementById(id),
  PAGE = 200;
const tools = {
  har: {
    title: "HAR analyser",
    accept: ".har,.json,application/json",
    limit: 50,
    description:
      "Request timeline, slow endpoints, HTTP errors, redirects and timing breakdowns. HAR files can contain credentials and cookies; common sensitive fields are hidden by default.",
  },
  lnk: {
    title: "LNK analyser",
    accept: ".lnk",
    limit: 2,
    description:
      "Inspect stored Windows shortcut targets, arguments, working directories and metadata. Shell IDs and environment variables are not resolved; nothing is launched.",
  },
  binary: {
    title: "Binary strings & carving",
    accept: "",
    limit: 100,
    description:
      "Find printable ASCII/Latin-1 UTF-16 strings, URLs and paths with byte offsets. PNG, GIF and JPEG boundaries can be validated for explicit extraction; PDF, ZIP and MZ hits are candidates only.",
  },
};
let detailGeneration = 0;
let kind = "har",
  worker = null,
  timer,
  report = null,
  sourceFile = null,
  page = 0,
  selected = null,
  filtered = [],
  generation = 0;
function stop() {
  clearTimeout(timer);
  worker?.terminate();
  worker = null;
  $("analyse").disabled = false;
  $("cancel").hidden = true;
}
function clear({ keepFile = false } = {}) {
  generation++;
  stop();
  report = null;
  sourceFile = null;
  selected = null;
  filtered = [];
  page = 0;
  $("results").hidden = true;
  if (!keepFile) $("file").value = "";
  $("search").value = "";
  $("reveal").checked = false;
  for (const id of [
    "source",
    "summary",
    "lnk-target",
    "warnings",
    "columns",
    "rows",
    "timings",
  ])
    $(id).replaceChildren();
  $("detail").textContent = "";
  $("extract").hidden = true;
  $("status").textContent = "No file open.";
}
function route() {
  clear();
  kind = Object.hasOwn(tools, location.hash.slice(1))
    ? location.hash.slice(1)
    : "har";
  const tool = tools[kind];
  $("title").textContent = tool.title;
  document.title = tool.title + " — d0xd tools";
  $("description").textContent = tool.description;
  $("file").accept = tool.accept;
  $("limit").textContent = `Up to ${tool.limit} MiB · stays on this device`;
  $("binary-options").hidden = kind !== "binary";
  for (const a of document.querySelectorAll(".viewer-tabs a"))
    a.setAttribute("aria-current", a.hash === "#" + kind ? "page" : "false");
}
addEventListener("hashchange", route);
route();
$("clear").onclick = clear;
$("cancel").onclick = () => {
  stop();
  $("status").textContent = "Analysis cancelled.";
};
$("file").onchange = () => {
  const file = $("file").files[0];
  clear({ keepFile: true });
  if (file) {
    sourceFile = file;
    $("status").textContent = "File selected. Analyse locally to continue.";
  }
};
$("analyse").onclick = () => {
  const file = $("file").files[0] || sourceFile;
  clear({ keepFile: true });
  if (!file) {
    $("status").textContent = "Choose a file first.";
    return;
  }
  sourceFile = file;
  if (file.size > tools[kind].limit * 1024 * 1024) {
    $("status").textContent = `File exceeds ${tools[kind].limit} MiB.`;
    return;
  }
  const minLength = Number($("min-length").value);
  if (
    kind === "binary" &&
    (!Number.isInteger(minLength) || minLength < 4 || minLength > 256)
  ) {
    $("status").textContent = "Minimum string length must be 4–256.";
    return;
  }
  $("analyse").disabled = true;
  $("cancel").hidden = false;
  $("status").textContent = "Analysing locally and calculating SHA-256…";
  worker = new Worker("./worker.mjs", { type: "module" });
  worker.onmessage = ({ data }) => {
    stop();
    if (data.error) {
      $("status").textContent = data.error;
      return;
    }
    report = data.report;
    render();
  };
  worker.onerror = () => {
    stop();
    $("status").textContent = "Analysis worker failed. Clear and try again.";
  };
  timer = setTimeout(() => {
    stop();
    $("status").textContent = "Analysis exceeded 45 seconds and was stopped.";
  }, 45000);
  worker.postMessage({ file, kind, minLength });
};
function facts(target, object) {
  const fragment = document.createDocumentFragment();
  for (const [key, value] of Object.entries(object)) {
    const dt = document.createElement("dt"),
      dd = document.createElement("dd");
    dt.textContent = key;
    dd.textContent = String(value);
    fragment.append(dt, dd);
  }
  $(target).replaceChildren(fragment);
}
function cards(object) {
  $("summary").replaceChildren();
  for (const [key, value] of Object.entries(object)) {
    const d = document.createElement("div"),
      label = document.createElement("span"),
      number = document.createElement("strong");
    label.textContent = key;
    number.textContent = value;
    d.append(label, number);
    $("summary").append(d);
  }
}
function options() {
  const values =
    kind === "har"
      ? [
          ["all", "All requests"],
          ["errors", "HTTP errors / failed"],
          ["redirects", "Redirects"],
          ["sensitive", "Sensitive fields present"],
        ]
      : [
          ["strings", "All strings"],
          ["urls", "URL strings"],
          ["paths", "Path strings"],
          ["carving", "Carving / signature hits"],
        ];
  $("view").replaceChildren(
    ...values.map(([value, label]) => new Option(label, value)),
  );
  $("sort-label").hidden = $("sort").hidden = kind !== "har";
  $("reveal-label").hidden = kind !== "har";
  $("list-options").hidden = kind === "lnk";
  $("lnk-target").hidden = kind !== "lnk";
  $("strings-export").hidden = true;
}
function render() {
  page = 0;
  selected = null;
  options();
  $("results").hidden = false;
  $("status").textContent =
    "Analysis complete. Content is shown as inert text.";
  facts("source", {
    File: report.source.name,
    Bytes: report.source.size,
    "SHA-256": report.source.sha256,
  });
  for (const warning of report.warnings) {
    const li = document.createElement("li");
    li.textContent = warning;
    $("warnings").append(li);
  }
  if (kind === "har")
    cards({
      Requests: report.summary.requests,
      "Errors / failed": report.summary.errors,
      Redirects: report.summary.redirects,
      "Sensitive requests": report.summary.sensitiveRequests,
      "Known transfer bytes": report.summary.knownTransferBytes,
      "Unknown transfer sizes": report.summary.unknownTransferRequests,
    });
  else if (kind === "binary")
    cards({
      Strings: report.summary.strings,
      "Signature hits": report.summary.signatureHits,
      "Extractable images": report.summary.extractable,
      "Minimum length": report.summary.minLength,
    });
  else {
    facts(
      "lnk-target",
      Object.fromEntries(
        Object.entries({
          "Local base path": report.target.localBasePath,
          "Network share": report.target.network?.share,
          "Common suffix": report.target.commonPathSuffix,
          "Relative path": report.strings.relativePath,
          "Environment target": report.target.environmentPath,
          Arguments: report.strings.arguments,
          "Working directory": report.strings.workingDirectory,
          Description: report.strings.description,
          "Icon location": report.strings.iconLocation,
        }).filter(([, value]) => value),
      ),
    );
    cards({
      "Reported target bytes": report.header.reportedTargetSize,
      "Extra data blocks": report.extraBlocks.length,
    });
    $("detail-title").textContent =
      "Stored target, launch arguments and metadata";
    $("detail").textContent = JSON.stringify(
      {
        target: report.target,
        strings: report.strings,
        header: report.header,
        extraBlocks: report.extraBlocks,
      },
      null,
      2,
    );
    return;
  }
  filter();
}
function filter() {
  if (!report || kind === "lnk") return;
  const query = $("search").value.toLowerCase(),
    view = $("view").value;
  page = 0;
  selected = null;
  if (kind === "har") {
    filtered = report.entries.filter(
      (e) =>
        (view !== "errors" || e.status >= 400 || e.status === 0) &&
        (view !== "redirects" || (e.status >= 300 && e.status < 400)) &&
        (view !== "sensitive" || e.sensitive.length) &&
        [
          e.method,
          $("reveal").checked ? e.url : redactUrl(e.url),
          e.host,
          e.status,
          e.mimeType,
        ]
          .join(" ")
          .toLowerCase()
          .includes(query),
    );
    const sort = $("sort").value;
    filtered.sort((a, b) =>
      sort === "slow"
        ? (b.time ?? -1) - (a.time ?? -1)
        : sort === "status"
          ? a.status - b.status
          : (a.start ?? Infinity) - (b.start ?? Infinity) || a.id - b.id,
    );
  } else if (view === "carving")
    filtered = report.hits.filter((e) =>
      [e.type, e.status, e.offsetHex, e.reason]
        .join(" ")
        .toLowerCase()
        .includes(query),
    );
  else
    filtered = report.strings.filter(
      (e) =>
        (view !== "urls" || e.category === "URL") &&
        (view !== "paths" || e.category === "Path") &&
        [e.text, e.encoding, e.offsetHex]
          .join(" ")
          .toLowerCase()
          .includes(query),
    );
  $("strings-export").hidden = kind !== "binary" || view === "carving";
  renderRows();
  show(0);
}
function tableHeaders(labels) {
  const tr = document.createElement("tr");
  for (const label of labels) {
    const th = document.createElement("th");
    th.textContent = label;
    tr.append(th);
  }
  $("columns").replaceChildren(tr);
}
function renderRows(focus = false) {
  const carving = kind === "binary" && $("view").value === "carving";
  tableHeaders(
    kind === "har"
      ? [
          "Entry",
          "Status",
          "Method",
          "URL / host",
          "Time (ms)",
          "Start (ms)",
          "Timeline",
          "Sensitive",
        ]
      : carving
        ? ["Offset", "Format", "Finding", "Size / bytes"]
        : ["Offset", "Encoding", "Category", "String preview"],
  );
  const fragment = document.createDocumentFragment();
  for (
    let i = page * PAGE;
    i < Math.min(filtered.length, (page + 1) * PAGE);
    i++
  ) {
    const entry = filtered[i],
      tr = document.createElement("tr");
    tr.dataset.index = i;
    tr.setAttribute("aria-selected", String(selected === i));
    const first = document.createElement("td"),
      button = document.createElement("button");
    button.type = "button";
    button.className = "select-row";
    button.dataset.index = i;
    button.textContent = kind === "har" ? entry.id : entry.offsetHex;
    button.onclick = () => show(i);
    first.append(button);
    tr.append(first);
    const values =
      kind === "har"
        ? [
            entry.status,
            entry.method,
            $("reveal").checked ? entry.url : redactUrl(entry.url),
            entry.time === null ? "Unknown" : entry.time.toFixed(1),
            entry.relativeStart === null
              ? "Unknown"
              : entry.relativeStart.toFixed(1),
          ]
        : carving
          ? [
              entry.type,
              entry.status,
              entry.extractable ? entry.size : "Unknown",
            ]
          : [
              entry.encoding,
              entry.category,
              entry.text.slice(0, 240) + (entry.text.length > 240 ? "…" : ""),
            ];
    for (const value of values) {
      const td = document.createElement("td");
      td.textContent = value;
      tr.append(td);
    }
    if (kind === "har") {
      const td = document.createElement("td"),
        bar = document.createElement("div"),
        span = document.createElement("span");
      bar.className = "waterfall";
      bar.setAttribute(
        "aria-label",
        `Start ${entry.relativeStart ?? "unknown"} ms, duration ${entry.time ?? "unknown"} ms`,
      );
      if (entry.relativeStart !== null && entry.time !== null) {
        const total = Math.max(1, report.summary.duration);
        span.style.setProperty(
          "--start",
          `${Math.min(100, (entry.relativeStart / total) * 100)}%`,
        );
        span.style.setProperty(
          "--duration",
          `${Math.min(100, (entry.time / total) * 100)}%`,
        );
        bar.append(span);
      }
      td.append(bar);
      tr.append(td);
      const cues = document.createElement("td");
      cues.textContent = entry.sensitive.length
        ? entry.sensitive.join("; ")
        : "—";
      tr.append(cues);
    }
    fragment.append(tr);
  }
  $("rows").replaceChildren(fragment);
  $("count").textContent =
    `${filtered.length} matching records · 200 per page. Up / Down selects the next entry.`;
  $("page").textContent =
    `Page ${page + 1} / ${Math.max(1, Math.ceil(filtered.length / PAGE))}`;
  $("previous").disabled = page === 0;
  $("next").disabled = (page + 1) * PAGE >= filtered.length;
  if (focus)
    $("rows").querySelector(`button[data-index="${selected}"]`)?.focus();
}
function timings(entry) {
  $("timings").replaceChildren();
  const bars = document.createElement("div"),
    labels = document.createElement("div");
  bars.className = "phases";
  labels.className = "phase-labels";
  for (const [key, value] of Object.entries(entry.timings)) {
    const label = document.createElement("span");
    label.textContent = `${key}: ${value === null ? "unavailable" : value.toFixed(1) + " ms"}`;
    labels.append(label);
    if (key !== "ssl" && value > 0) {
      const bar = document.createElement("span");
      bar.className = "phase";
      bar.style.setProperty("--fraction", String(value));
      bar.title = label.textContent;
      bars.append(bar);
    }
  }
  const note = document.createElement("p");
  note.className = "description";
  note.textContent =
    "SSL is included in connect and is not added again. Timings are capture-reported; unavailable phases are not treated as measured zero.";
  $("timings").append(bars, labels, note);
}
async function show(index) {
  const request = ++detailGeneration;
  selected = filtered.length ? index : null;
  $("timings").replaceChildren();
  $("extract").hidden = true;
  if (selected === null) {
    $("detail").textContent = "No matching records.";
    return;
  }
  const entry = filtered[index];
  for (const tr of $("rows").children)
    tr.setAttribute(
      "aria-selected",
      String(Number(tr.dataset.index) === index),
    );
  if (kind === "har") {
    $("detail-title").textContent =
      `Request ${entry.id} · ${entry.method} · HTTP ${entry.status}`;
    timings(entry);
    $("detail").textContent = JSON.stringify(
      harEntryView(entry, $("reveal").checked),
      null,
      2,
    );
  } else {
    $("detail-title").textContent =
      `${entry.offsetHex} · ${entry.type || entry.encoding}`;
    $("detail").textContent = JSON.stringify(entry, null, 2);
    $("extract").hidden = !entry.extractable;
    const token = generation,
      current = selected;
    const start = Math.max(0, entry.offset - 32),
      end = Math.min(sourceFile.size, entry.offset + 256),
      bytes = new Uint8Array(await sourceFile.slice(start, end).arrayBuffer());
    if (
      request !== detailGeneration ||
      token !== generation ||
      current !== selected
    )
      return;
    let preview = "";
    for (let i = 0; i < bytes.length; i += 16)
      preview +=
        (start + i).toString(16).padStart(8, "0") +
        "  " +
        Array.from(bytes.subarray(i, i + 16), (b) =>
          b.toString(16).padStart(2, "0"),
        ).join(" ") +
        "\n";
    $("detail").textContent += "\n\nNearby bytes (hex)\n" + preview;
  }
}
for (const id of ["search", "view", "sort"])
  $(id).addEventListener(id === "search" ? "input" : "change", filter);
$("reveal").onchange = filter;
$("previous").onclick = () => {
  page--;
  renderRows();
  show(page * PAGE);
};
$("next").onclick = () => {
  page++;
  renderRows();
  show(page * PAGE);
};
document.querySelector(".records").onkeydown = (event) => {
  if (!["ArrowUp", "ArrowDown"].includes(event.key)) return;
  event.preventDefault();
  const current = Number(
      event.target.closest("[data-index]")?.dataset.index ?? selected ?? 0,
    ),
    next = Math.max(
      0,
      Math.min(
        filtered.length - 1,
        current + (event.key === "ArrowDown" ? 1 : -1),
      ),
    );
  if (!filtered.length) return;
  page = Math.floor(next / PAGE);
  selected = next;
  renderRows(true);
  show(next);
};
function download(blob, name) {
  const url = URL.createObjectURL(blob),
    a = document.createElement("a");
  a.href = url;
  a.download = name;
  a.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}
$("extract").onclick = () => {
  const hit = filtered[selected];
  if (kind !== "binary" || !hit?.extractable || !sourceFile) return;
  download(
    new Blob([sourceFile.slice(hit.offset, hit.end)], {
      type: "application/octet-stream",
    }),
    `carved-${hit.offsetHex}.${hit.extension}`,
  );
};
$("export").onclick = () => {
  if (!report) return;
  const output =
    kind === "har"
      ? {
          ...report,
          sensitiveValuesIncluded: $("reveal").checked,
          entries: report.entries.map((e) =>
            harEntryView(e, $("reveal").checked),
          ),
        }
      : report;
  download(
    new Blob([JSON.stringify(output, null, 2)], { type: "application/json" }),
    `${kind}-analysis.json`,
  );
};
$("strings-export").onclick = () => {
  if (kind !== "binary" || $("view").value === "carving") return;
  const text = filtered
    .map(
      (s) =>
        `${s.offsetHex}\t${s.encoding}\t${JSON.stringify(s.text)}${s.truncated ? " [preview truncated]" : ""}`,
    )
    .join("\n");
  download(
    new Blob([text], { type: "text/plain;charset=utf-8" }),
    "binary-strings.txt",
  );
};
$("copy").onclick = async () => {
  try {
    await navigator.clipboard.writeText($("detail").textContent);
    $("status").textContent = "Selected details copied.";
  } catch {
    $("status").textContent =
      "Clipboard unavailable. Select the text or export the analysis.";
  }
};
addEventListener("pagehide", clear);
