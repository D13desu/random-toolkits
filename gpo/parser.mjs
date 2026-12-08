import { parseXml } from "../inspect/xml.mjs";
const children = (n) => Array.from(n.children || []);
const direct = (n, name) => children(n).filter((c) => c.localName === name);
const text = (n) => (n?.textContent || "").trim();
const field = (n, name) => text(direct(n, name)[0]);
const descendants = (n, name) =>
  Array.from(n.getElementsByTagNameNS("*", name));
const guid = (n) => {
  const s = descendants(n, "Identifier")
    .map(text)
    .find((x) => /^\{?[0-9a-f]{8}-[0-9a-f-]{27}\}?$/i.test(x));
  return s?.replace(/[{}]/g, "").toLowerCase() || "";
};
// Expanded namespace names avoid treating XML prefix changes as policy changes.
const expanded = (n) => `{${n.namespaceURI || ""}}${n.localName}`;
function canonical(n, omitGpo = false) {
  const attrs = Array.from(n.attributes || [])
    .filter((a) => a.namespaceURI !== "http://www.w3.org/2000/xmlns/")
    .map((a) => [
      expanded(a),
      a.localName === "type" ? a.value.replace(/^.*:/, "") : a.value,
    ])
    .sort((a, b) => a[0].localeCompare(b[0]));
  const list = children(n).filter((c) => !omitGpo || c.localName !== "GPO");
  return [
    expanded(n),
    attrs,
    list.length
      ? list
          .map((c) => canonical(c, omitGpo))
          .sort((a, b) => JSON.stringify(a).localeCompare(JSON.stringify(b)))
      : text(n),
  ];
}
function origin(n) {
  const refs = descendants(n, "GPO");
  return refs.map((g) => ({
    id: guid(g),
    name: field(g, "Name"),
    path: field(g, "Path"),
  }));
}
export function parseReport(source, Parser) {
  const doc = parseXml(source, Parser),
    root = doc.documentElement;
  if (
    root.localName !== "Rsop" ||
    root.namespaceURI !== "http://www.microsoft.com/GroupPolicy/Rsop"
  )
    throw Error(
      "Choose a gpresult /x XML report (RSoP namespace required), not a GPO definition or HTML report.",
    );
  const result = { scopes: [], warnings: [] };
  for (const scopeName of ["ComputerResults", "UserResults"]) {
    const node = direct(root, scopeName)[0];
    if (!node) continue;
    const scope = {
      name: scopeName === "ComputerResults" ? "Computer" : "User",
      context: {},
      gpos: [],
      settings: [],
      extensions: [],
    };
    for (const name of ["Name", "Domain", "SOM", "SecurityGroups"]) {
      const value = direct(node, name)[0];
      if (value) scope.context[name] = canonical(value);
    }
    for (const g of direct(node, "GPO")) {
      const id = guid(g) || field(g, "Path") || field(g, "Name");
      if (!id) {
        result.warnings.push(
          `${scope.name}: a GPO has no usable identity; comparison includes its full content.`,
        );
      }
      const status = {};
      for (const name of [
        "FilterAllowed",
        "AccessDenied",
        "Enabled",
        "IsValid",
        "FilterId",
        "FilterName",
        "FilterDescription",
        "ReasonDenied",
      ]) {
        const v = direct(g, name)[0];
        if (v) status[name] = text(v);
      }
      // Record observed flags, never infer successful application from missing flags.
      scope.gpos.push({
        key: id || JSON.stringify(canonical(g)),
        name: field(g, "Name") || id,
        status,
        path: field(g, "Path"),
        details: canonical(g),
      });
    }
    for (const data of direct(node, "ExtensionData")) {
      for (const ext of direct(data, "Extension")) {
        const kind =
          ext
            .getAttributeNS("http://www.w3.org/2001/XMLSchema-instance", "type")
            ?.replace(/^.*:/, "") || expanded(ext);
        scope.extensions.push(kind);
        for (const setting of children(ext)) {
          const identity = [
            "Name",
            "KeyName",
            "ValueName",
            "Identifier",
            "Path",
            "ServiceName",
            "AccountName",
            "Category",
          ]
            .map((k) => [k, field(setting, k)])
            .filter((x) => x[1]);
          const key = JSON.stringify([
            kind,
            expanded(setting),
            identity.length ? identity : canonical(setting, true),
          ]);
          scope.settings.push({
            key,
            name: identity.map((x) => x[1]).join(" · ") || setting.localName,
            extension: kind,
            value: canonical(setting, true),
            winningGpos: origin(setting),
          });
        }
      }
    }
    result.scopes.push(scope);
  }
  if (!result.scopes.length)
    throw Error("The report contains neither ComputerResults nor UserResults.");
  if (!result.scopes.some((s) => s.settings.length))
    result.warnings.push(
      "No extension setting records were found. Missing records do not mean a setting is disabled or not configured.",
    );
  return result;
}
export function compareReports(before, after) {
  const rows = [];
  const add = (scope, kind, name, a, b) => {
    if (JSON.stringify(a) !== JSON.stringify(b))
      rows.push({
        scope,
        kind,
        name,
        status:
          a === undefined
            ? "Only in B"
            : b === undefined
              ? "Only in A"
              : "Changed",
        before: a ?? null,
        after: b ?? null,
      });
  };
  const compareGroups = (scope, kind, a, b) => {
    const group = (list) => {
      const map = new Map();
      for (const item of list) {
        if (!map.has(item.key)) map.set(item.key, []);
        map.get(item.key).push(item);
      }
      for (const arr of map.values())
        arr.sort((a, b) => JSON.stringify(a).localeCompare(JSON.stringify(b)));
      return map;
    };
    const x = group(a),
      y = group(b);
    for (const key of new Set([...x.keys(), ...y.keys()])) {
      const left = x.get(key),
        right = y.get(key);
      add(scope, kind, (left || right)[0].name, left, right);
    }
  };
  for (const name of ["Computer", "User"]) {
    const a = before.scopes.find((s) => s.name === name),
      b = after.scopes.find((s) => s.name === name);
    if (!a || !b) {
      if (a || b)
        add(
          name,
          "Coverage",
          "Scope present",
          a ? true : undefined,
          b ? true : undefined,
        );
      continue;
    }
    for (const key of new Set([
      ...Object.keys(a.context),
      ...Object.keys(b.context),
    ]))
      add(name, "Context", key, a.context[key], b.context[key]);
    add(
      name,
      "Coverage",
      "Reported extensions",
      [...a.extensions].sort(),
      [...b.extensions].sort(),
    );
    compareGroups(name, "GPO", a.gpos, b.gpos);
    compareGroups(name, "Setting", a.settings, b.settings);
  }
  return rows;
}
