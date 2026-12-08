import { parseReport, compareReports } from "./parser.mjs";
const $ = (id) => document.getElementById(id);
let comparison = null,
  page = 0,
  generation = 0;
function reset() {
  generation++;
  comparison = null;
  page = 0;
  $("results").hidden = true;
  $("export").disabled = true;
  $("rows").replaceChildren();
  for (const id of [
    "before",
    "after",
    "coverage",
    "warnings",
    "count",
    "page",
    "status",
  ])
    $(id).textContent = "";
  $("details-title").textContent = "Select a difference";
}
function brief(value, kind) {
  if (value === null) return "Not recorded in this report";
  const leaves = (tree) => {
    if (!Array.isArray(tree)) return String(tree);
    if (
      tree.length === 3 &&
      typeof tree[0] === "string" &&
      tree[0].startsWith("{")
    ) {
      return Array.isArray(tree[2])
        ? tree[2].map(leaves).join("; ")
        : tree[0].replace(/^.*}/, "") + ": " + tree[2];
    }
    return tree.map(leaves).join("; ");
  };
  let result;
  if (kind === "GPO")
    result = value
      .map(
        (g) =>
          Object.entries(g.status)
            .map(([k, v]) => k + ": " + v)
            .join("; ") || "No application/filter flags recorded",
      )
      .join(" | ");
  else if (kind === "Setting")
    result = value
      .map(
        (s) =>
          leaves(s.value) +
          (s.winningGpos.length
            ? " · GPO: " +
              s.winningGpos
                .map((g) => g.name || g.id || "Unresolved reference")
                .join(", ")
            : " · No winning GPO reference"),
      )
      .join(" | ");
  else result = leaves(value);
  return result.length > 240
    ? result.slice(0, 240) + "… (see details)"
    : result;
}
function show() {
  const query = $("search").value.toLowerCase(),
    kind = $("kind").value;
  const rows = comparison.differences.filter(
    (r) =>
      (!kind || r.kind === kind) &&
      (!query || JSON.stringify(r).toLowerCase().includes(query)),
  );
  page = Math.max(
    0,
    Math.min(page, Math.max(0, Math.ceil(rows.length / 50) - 1)),
  );
  $("rows").replaceChildren();
  for (const row of rows.slice(page * 50, page * 50 + 50)) {
    const tr = document.createElement("tr");
    for (const value of [
      row.scope,
      row.kind,
      row.name,
      row.status,
      brief(row.before, row.kind),
      brief(row.after, row.kind),
    ]) {
      const td = document.createElement("td");
      td.textContent = value;
      tr.append(td);
    }
    const td = document.createElement("td"),
      button = document.createElement("button");
    button.textContent = "View details";
    button.setAttribute("aria-label", "View " + row.name);
    button.addEventListener("click", () => {
      $("details-title").textContent = row.scope + " · " + row.name;
      $("before").textContent = JSON.stringify(row.before, null, 2);
      $("after").textContent = JSON.stringify(row.after, null, 2);
    });
    td.append(button);
    tr.append(td);
    $("rows").append(tr);
  }
  $("count").textContent =
    `${rows.length} matching differences · ${comparison.differences.length} total. ${comparison.differences.length ? "" : "No differences found in the extracted records; review coverage before concluding the reports are equivalent."}`;
  $("page").textContent =
    `Page ${page + 1} / ${Math.max(1, Math.ceil(rows.length / 50))}`;
  $("previous").disabled = page === 0;
  $("next").disabled = (page + 1) * 50 >= rows.length;
}
async function read(file) {
  if (!file || file.size > 2 * 1024 * 1024)
    throw Error("Choose two gpresult XML files, up to 2 MiB each.");
  const bytes = new Uint8Array(await file.arrayBuffer());
  let encoding = "utf-8";
  if (
    (bytes[0] === 255 && bytes[1] === 254) ||
    (bytes[0] === 60 && bytes[1] === 0)
  )
    encoding = "utf-16le";
  else if (
    (bytes[0] === 254 && bytes[1] === 255) ||
    (bytes[0] === 0 && bytes[1] === 60)
  )
    encoding = "utf-16be";
  const source = new TextDecoder(encoding, { fatal: true }).decode(bytes);
  const sha256 = Array.from(
    new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)),
    (b) => b.toString(16).padStart(2, "0"),
  ).join("");
  return {
    file: { name: file.name, size: file.size, sha256 },
    report: parseReport(source),
  };
}
$("compare").addEventListener("click", async () => {
  reset();
  const token = generation;
  $("compare").disabled = true;
  $("status").textContent = "Reading and comparing reports locally…";
  try {
    const [a, b] = await Promise.all([
      read($("a").files[0]),
      read($("b").files[0]),
    ]);
    if (token !== generation) return;
    comparison = {
      format: "d0xd-gpo-comparison-v1",
      a,
      b,
      differences: compareReports(a.report, b.report),
    };
    $("coverage").textContent = [
      ["A", a],
      ["B", b],
    ]
      .map(
        ([label, r]) =>
          `${label}: ${r.file.name}\nSHA-256: ${r.file.sha256}\n` +
          r.report.scopes
            .map(
              (s) =>
                `${s.name}: ${s.gpos.length} GPO records, ${s.settings.length} setting records\nContext: ${JSON.stringify(s.context)}`,
            )
            .join("\n"),
      )
      .join("\n\n");
    $("warnings").textContent = [
      ...a.report.warnings.map((x) => "A: " + x),
      ...b.report.warnings.map((x) => "B: " + x),
    ].join("\n");
    $("results").hidden = false;
    $("export").disabled = false;
    $("status").textContent =
      "Comparison complete. Files stayed on this device.";
    show();
  } catch (e) {
    if (token === generation) $("status").textContent = e.message;
  } finally {
    $("compare").disabled = false;
  }
});
for (const id of ["a", "b"]) $(id).addEventListener("change", reset);
$("clear").addEventListener("click", () => {
  reset();
  $("a").value = "";
  $("b").value = "";
  $("search").value = "";
  $("kind").value = "";
});
for (const id of ["search", "kind"])
  $(id).addEventListener("input", () => {
    page = 0;
    if (comparison) show();
  });
$("previous").addEventListener("click", () => {
  page--;
  show();
});
$("next").addEventListener("click", () => {
  page++;
  show();
});
$("export").addEventListener("click", () => {
  if (!comparison) return;
  const url = URL.createObjectURL(
      new Blob([JSON.stringify(comparison, null, 2)], {
        type: "application/json",
      }),
    ),
    a = document.createElement("a");
  a.href = url;
  a.download = "gpo-comparison.json";
  a.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
});
