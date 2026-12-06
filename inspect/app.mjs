import { INSPECTION_TIMEOUT_MS } from "./libmagic.mjs";
import { parseXml, formatXml, xmlTree } from "./xml.mjs";
const $ = (id) => document.getElementById(id);
let inspectionTimer;
let rows = [],
  selected = 0,
  page = 0,
  expanded = new Set(),
  formatted = "",
  worker = null,
  report = null,
  xmlGeneration = 0;
function route() {
  const file = location.hash === "#file";
  $("file-panel").hidden = !file;
  $("xml-panel").hidden = file;
}
addEventListener("hashchange", route);
route();
function save(text, name, type) {
  const url = URL.createObjectURL(new Blob([text], { type })),
    a = document.createElement("a");
  a.href = url;
  a.download = name;
  a.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}
async function copy(value, status) {
  try {
    await navigator.clipboard.writeText(value);
    $(status).textContent = "Copied.";
  } catch {
    $(status).textContent =
      "Clipboard unavailable. Select the text or download instead.";
  }
}
function invalidateXml() {
  xmlGeneration++;
  rows = [];
  formatted = "";
  $("xml-results").hidden = true;
  $("copy-xml").disabled = $("save-xml").disabled = true;
  $("tree").replaceChildren();
  $("xml-output").textContent = $("node-detail").textContent = "";
}
$("xml-input").addEventListener("input", invalidateXml);
$("xml-file").onchange = async () => {
  invalidateXml();
  const token = xmlGeneration,
    file = $("xml-file").files[0];
  if (!file) return;
  try {
    if (file.size > 2 * 1024 * 1024) throw Error("XML file exceeds 2 MiB.");
    const b = new Uint8Array(await file.arrayBuffer());
    if (token !== xmlGeneration) return;
    let encoding = "utf-8";
    if (b[0] === 255 && b[1] === 254) encoding = "utf-16le";
    else if (b[0] === 254 && b[1] === 255) encoding = "utf-16be";
    else if (b[0] === 0 && b[1] === 60) encoding = "utf-16be";
    else if (b[0] === 60 && b[1] === 0) encoding = "utf-16le";
    else {
      const declaration = new TextDecoder()
        .decode(b.subarray(0, 200))
        .match(/^\s*<\?xml\s[^?]*encoding\s*=\s*["']([^"']+)["']/);
      if (declaration) encoding = declaration[1];
    }
    $("xml-input").value = new TextDecoder(encoding, { fatal: true }).decode(b);
    $("xml-status").textContent = "XML loaded. Select Format & build tree.";
  } catch (e) {
    if (token === xmlGeneration) $("xml-status").textContent = e.message;
  }
};
$("format").onclick = () => {
  invalidateXml();
  try {
    const doc = parseXml($("xml-input").value);
    formatted = formatXml(doc, Number($("indent").value));
    rows = xmlTree(doc);
    expanded = new Set(rows.filter((r) => r.depth < 3).map((r) => r.id));
    selected = 0;
    page = 0;
    $("tree-search").value = "";
    $("xml-output").textContent = formatted;
    $("xml-results").hidden = false;
    $("copy-xml").disabled = $("save-xml").disabled = false;
    $("xml-status").textContent =
      `Valid XML · ${rows.length} visible-content nodes · UTF-8 output. Mixed text and xml:space preserved.`;
    renderTree();
    selectNode(0);
  } catch (e) {
    $("xml-status").textContent = e.message;
  }
};
$("copy-xml").onclick = () => copy(formatted, "xml-status");
$("save-xml").onclick = () =>
  save(formatted, "formatted.xml", "application/xml;charset=utf-8");
$("clear-xml").onclick = () => {
  invalidateXml();
  $("xml-input").value = $("xml-file").value = $("tree-search").value = "";
  $("xml-status").textContent = "XML cleared.";
};
function visibleRows() {
  const query = $("tree-search").value.toLowerCase();
  if (query) {
    const matches = new Set();
    for (const r of rows)
      if (
        (r.label + " " + r.value + " " + r.path).toLowerCase().includes(query)
      ) {
        let id = r.id;
        while (id !== null && !matches.has(id)) {
          matches.add(id);
          id = rows[id].parent;
        }
      }
    return rows.filter((r) => matches.has(r.id));
  }
  return rows.filter((r) => {
    let id = r.parent;
    while (id !== null) {
      if (!expanded.has(id)) return false;
      id = rows[id].parent;
    }
    return true;
  });
}
function selectNode(id) {
  selected = id;
  const r = rows[id];
  if (!r) return;
  $("node-detail").textContent =
    `${r.path}\nNamespace: ${r.namespace || "(none)"}\n\n${r.value || "(no attributes / value)"}\n\n` +
    new XMLSerializer().serializeToString(r.node).slice(0, 65536);
  for (const element of $("tree").children)
    element.setAttribute(
      "aria-selected",
      String(Number(element.dataset.id) === id),
    );
}
function renderTree(focus = false) {
  const visible = visibleRows();
  page = Math.min(page, Math.max(0, Math.ceil(visible.length / 200) - 1));
  const fragment = document.createDocumentFragment();
  for (const r of visible.slice(page * 200, page * 200 + 200)) {
    const row = document.createElement("div");
    row.className = "tree-row";
    row.dataset.id = r.id;
    row.role = "treeitem";
    row.setAttribute("aria-level", r.depth + 1);
    row.setAttribute("aria-selected", String(r.id === selected));
    const spacer = document.createElement("span");
    spacer.className = "tree-indent";
    spacer.style.setProperty("--depth", Math.min(r.depth, 20));
    row.append(spacer);
    const hasChildren = rows[r.id + 1]?.parent === r.id;
    const toggle = document.createElement("button");
    toggle.type = "button";
    toggle.className = "toggle";
    toggle.textContent = hasChildren ? (expanded.has(r.id) ? "−" : "+") : "·";
    toggle.disabled = !hasChildren;
    toggle.setAttribute("aria-label", "Toggle " + r.label);
    if (hasChildren)
      row.setAttribute("aria-expanded", String(expanded.has(r.id)));
    toggle.onclick = () => {
      expanded.has(r.id) ? expanded.delete(r.id) : expanded.add(r.id);
      renderTree();
    };
    const button = document.createElement("button");
    button.type = "button";
    button.textContent = r.label;
    button.dataset.select = r.id;
    button.onclick = () => selectNode(r.id);
    row.append(toggle, button);
    fragment.append(row);
  }
  $("tree").replaceChildren(fragment);
  $("tree-count").textContent =
    `${visible.length} nodes · page ${page + 1} / ${Math.max(1, Math.ceil(visible.length / 200))}`;
  $("tree-prev").disabled = !page;
  $("tree-next").disabled = (page + 1) * 200 >= visible.length;
  if (focus) $("tree").querySelector(`[data-select="${selected}"]`)?.focus();
}
$("tree-search").oninput = () => {
  page = 0;
  renderTree();
};
$("tree-prev").onclick = () => {
  page--;
  renderTree();
};
$("tree-next").onclick = () => {
  page++;
  renderTree();
};
$("tree").onkeydown = (event) => {
  if (!["ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight"].includes(event.key))
    return;
  event.preventDefault();
  const visible = visibleRows(),
    current = Number(event.target.closest("[data-id]")?.dataset.id ?? selected);
  selected = current;
  let index = visible.findIndex((r) => r.id === current);
  if (event.key === "ArrowDown")
    index = Math.min(visible.length - 1, index + 1);
  if (event.key === "ArrowUp") index = Math.max(0, index - 1);
  if (event.key === "ArrowRight") expanded.add(current);
  if (event.key === "ArrowLeft") {
    if (expanded.has(current)) expanded.delete(current);
    else if (rows[current].parent !== null)
      index = visible.findIndex((r) => r.id === rows[current].parent);
  }
  selected = visible[index]?.id ?? current;
  page = Math.floor(Math.max(0, index) / 200);
  selectNode(selected);
  renderTree(true);
};
function cancel() {
  clearTimeout(inspectionTimer);
  worker?.terminate();
  worker = null;
  $("cancel").hidden = true;
  $("analyse").disabled = false;
}
function clearFile() {
  cancel();
  report = null;
  $("file-results").hidden = true;
  $("export").disabled = true;
  for (const id of [
    "file-summary",
    "warnings",
    "pe-headers",
    "sections",
    "imports",
    "resources",
  ])
    $(id).replaceChildren();
  for (const id of ["hex", "exports", "certificates", "signature"])
    $(id).textContent = "";
}
$("file-input").onchange = () => {
  clearFile();
  $("file-status").textContent = "File selected. Inspect locally to continue.";
};
$("clear-file").onclick = () => {
  clearFile();
  $("file-input").value = "";
  $("file-status").textContent = "File cleared.";
};
$("cancel").onclick = () => {
  cancel();
  $("file-status").textContent = "Inspection cancelled.";
};
$("analyse").onclick = () => {
  clearFile();
  const file = $("file-input").files[0];
  if (!file) {
    $("file-status").textContent = "Choose a file first.";
    return;
  }
  if (file.size > 100 * 1024 * 1024) {
    $("file-status").textContent = "File exceeds 100 MiB.";
    return;
  }
  $("analyse").disabled = true;
  $("cancel").hidden = false;
  $("file-status").textContent = "Inspecting file and calculating SHA-256…";
  worker = new Worker("./worker.mjs", { type: "module" });
  worker.onmessage = ({ data }) => {
    if (data.progress) {
      $("file-status").textContent = data.progress;
      return;
    }
    cancel();
    if (data.error) {
      $("file-status").textContent = data.error;
      return;
    }
    report = data.result;
    renderReport();
  };
  worker.onerror = () => {
    cancel();
    $("file-status").textContent =
      "Inspection worker failed. Clear and try again.";
  };
  inspectionTimer = setTimeout(() => {
    cancel();
    $("file-status").textContent =
      "Inspection exceeded 45 seconds and was stopped. Try a smaller file or retry after the engine has downloaded.";
  }, INSPECTION_TIMEOUT_MS);
  worker.postMessage({ file });
};
function facts(target, values) {
  const fragment = document.createDocumentFragment();
  for (const [key, value] of Object.entries(values)) {
    const dt = document.createElement("dt"),
      dd = document.createElement("dd");
    dt.textContent = key
      .replace(/([a-z])([A-Z])/g, "$1 $2")
      .replace(/^./, (c) => c.toUpperCase());
    dd.textContent = String(value);
    fragment.append(dt, dd);
  }
  $(target).replaceChildren(fragment);
}
function detail(target, title, value) {
  const d = document.createElement("details"),
    s = document.createElement("summary"),
    p = document.createElement("pre");
  s.textContent = title;
  p.textContent = value;
  d.append(s, p);
  $(target).append(d);
}
function renderImports() {
  const q = $("import-search").value.toLowerCase();
  $("imports").replaceChildren();
  for (const [kind, items] of [
    ["Import", report?.pe?.imports || []],
    ["Delay import", report?.pe?.delayImports || []],
  ])
    for (const item of items) {
      const libraryMatch = item.library.toLowerCase().includes(q),
        matches = libraryMatch
          ? item.symbols
          : item.symbols.filter((s) => s.toLowerCase().includes(q));
      if (libraryMatch || matches.length)
        detail(
          "imports",
          `${kind} · ${item.library} · ${matches.length} symbols`,
          matches.join("\n") || "(no named symbols)",
        );
    }
}
$("import-search").oninput = renderImports;
function renderReport() {
  const r = report;
  $("file-results").hidden = false;
  $("export").disabled = false;
  $("file-status").textContent = r.identification?.fallback
    ? "Inspection complete. Basic detection only: libmagic was unavailable."
    : "Inspection complete. Identified locally with libmagic; detailed PE analysis is shown when available.";
  facts("file-summary", {
    Filename: r.name,
    Bytes: r.size,
    Format: r.format,
    "Identification engine":
      r.identification?.engine || "Basic built-in detector",
    ...(r.basicDetection?.extensions.length
      ? {
          "Basic extension check": `${r.basicDetection.format}: ${r.basicDetection.extensionCheck}`,
        }
      : {}),
    "SHA-256": r.sha256,
  });
  $("hex").textContent = r.preview;
  for (const message of r.warnings.length
    ? r.warnings
    : ["No parser observations. This is not a safety verdict."]) {
    const li = document.createElement("li");
    li.textContent = message;
    $("warnings").append(li);
  }
  $("pe-results").hidden = !r.pe;
  if (!r.pe) return;
  const {
    sections,
    imports,
    delayImports,
    exports,
    resources,
    certificates,
    signature,
    ...headers
  } = r.pe;
  facts("pe-headers", headers);
  for (const s of sections) {
    const tr = document.createElement("tr");
    for (const v of [
      s.name,
      "0x" + s.rva.toString(16),
      s.virtualSize,
      s.rawOffset,
      s.rawSize,
      s.permissions,
      `${s.entropy} / ${s.entropySampleBytes}`,
    ]) {
      const td = document.createElement("td");
      td.textContent = v;
      tr.append(td);
    }
    $("sections").append(tr);
  }
  $("import-search").value = "";
  renderImports();
  $("exports").textContent = exports.length
    ? JSON.stringify(exports, null, 2)
    : "No exports found.";
  for (const resource of resources)
    detail(
      "resources",
      `${resource.type} · ${resource.path.join(" / ")} · ${resource.size} bytes`,
      JSON.stringify(resource, null, 2),
    );
  if (!resources.length) $("resources").textContent = "No resources found.";
  $("signature").textContent = signature;
  $("certificates").textContent = JSON.stringify(certificates, null, 2);
}
$("export").onclick = () =>
  save(
    JSON.stringify(report, null, 2),
    "file-inspection.json",
    "application/json",
  );
addEventListener("pagehide", () => {
  cancel();
  invalidateXml();
});
