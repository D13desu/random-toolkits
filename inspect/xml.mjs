const declarations = new WeakMap();
const escapeText = (s) =>
  s
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/\r/g, "&#13;");
const escapeAttr = (s) =>
  escapeText(s)
    .replace(/"/g, "&quot;")
    .replace(/\n/g, "&#10;")
    .replace(/\t/g, "&#9;");
export function parseXml(source, Parser = globalThis.DOMParser) {
  if (new TextEncoder().encode(source).length > 2 * 1024 * 1024)
    throw Error("XML input exceeds 2 MiB.");
  // Strip lexical regions before checking declarations or depth; CDATA is literal text.
  const structural = source.replace(
    /<!--[\s\S]*?-->|<!\[CDATA\[[\s\S]*?\]\]>|<\?[\s\S]*?\?>/g,
    "",
  );
  if (/<!DOCTYPE|<!ENTITY/i.test(structural))
    throw Error("DTD and entity declarations are not supported.");
  let depth = 0,
    count = 0;
  for (const match of structural.matchAll(/<\/?[A-Za-z_][^>]*>/g)) {
    if (match[0].startsWith("</")) depth--;
    else {
      if (++count > 20000 || ++depth > 128)
        throw Error("XML exceeds 20,000 elements or 128 levels.");
      if (/\/>$/.test(match[0])) depth--;
    }
  }
  const doc = new Parser().parseFromString(source, "application/xml");
  if (
    doc.getElementsByTagNameNS(
      "http://www.mozilla.org/newlayout/xml/parsererror.xml",
      "parsererror",
    ).length ||
    doc.getElementsByTagNameNS("http://www.w3.org/1999/xhtml", "parsererror")
      .length
  )
    throw Error(doc.documentElement.textContent.slice(0, 1000));
  if (!doc.documentElement) throw Error("XML needs a root element.");
  if (doc.doctype) throw Error("DTD declarations are not supported.");
  let nodes = 0,
    elements = 0;
  function check(node, level) {
    if (
      ++nodes > 40000 ||
      level > 128 ||
      (node.nodeType === 1 && ++elements > 20000)
    )
      throw Error("XML exceeds the node or depth limit.");
    for (const child of node.childNodes) check(child, level + 1);
  }
  check(doc, 0);
  const declaration = source.match(/^\s*<\?xml\s+([^?]*)\?>/);
  declarations.set(doc, {
    version:
      declaration?.[1].match(/version\s*=\s*["']([^"']+)["']/)?.[1] || "1.0",
    standalone: declaration?.[1].match(
      /standalone\s*=\s*["'](yes|no)["']/,
    )?.[1],
  });
  return doc;
}
export function formatXml(doc, spaces = 2) {
  const unit = " ".repeat(spaces);
  function serialize(node, depth, preserve = false) {
    if (node.nodeType === 1) {
      const setting = node.getAttributeNS(
        "http://www.w3.org/XML/1998/namespace",
        "space",
      );
      if (setting === "preserve") preserve = true;
      else if (setting === "default") preserve = false;
      const attrs = Array.from(
        node.attributes,
        (a) => ` ${a.name}="${escapeAttr(a.value)}"`,
      ).join("");
      if (!node.childNodes.length) return `<${node.tagName}${attrs}/>`;
      const children = Array.from(node.childNodes);
      const structured =
        !preserve &&
        children.some((c) => c.nodeType === 1) &&
        !children.some(
          (c) =>
            c.nodeType === 4 || (c.nodeType === 3 && /[^\t\n\r ]/.test(c.data)),
        );
      const content = structured
        ? "\n" +
          children
            .filter((c) => c.nodeType !== 3 || /[^\t\n\r ]/.test(c.data))
            .map(
              (c) => unit.repeat(depth + 1) + serialize(c, depth + 1, preserve),
            )
            .join("\n") +
          "\n" +
          unit.repeat(depth)
        : children.map((c) => serialize(c, depth + 1, preserve)).join("");
      return `<${node.tagName}${attrs}>${content}</${node.tagName}>`;
    }
    if (node.nodeType === 3) return escapeText(node.data);
    if (node.nodeType === 4) return `<![CDATA[${node.data}]]>`;
    if (node.nodeType === 8) return `<!--${node.data}-->`;
    if (node.nodeType === 7)
      return `<?${node.target}${node.data ? " " + node.data : ""}?>`;
    return "";
  }
  // UTF-8 output declaration; native DOMParser does not retain XML declarations.
  const meta = declarations.get(doc) || { version: "1.0" };
  const declaration = `<?xml version="${meta.version}" encoding="UTF-8"${meta.standalone ? ' standalone="' + meta.standalone + '"' : ""}?>\n`;
  const result =
    declaration +
    Array.from(doc.childNodes, (n) => serialize(n, 0))
      .filter(Boolean)
      .join("\n");
  if (new TextEncoder().encode(result).length > 8 * 1024 * 1024)
    throw Error("Formatted output exceeds 8 MiB.");
  return result;
}
export function xmlTree(doc) {
  const rows = [];
  function visit(node, path, depth, parent) {
    if (node.nodeType === 3 && !/[^\t\n\r ]/.test(node.data)) return;
    const id = rows.length;
    const label =
      node.nodeType === 1
        ? `<${node.tagName}>`
        : node.nodeType === 3
          ? "#text"
          : node.nodeType === 4
            ? "#cdata"
            : node.nodeType === 8
              ? "#comment"
              : `?${node.nodeName}`;
    rows.push({
      id,
      parent,
      depth,
      path,
      label,
      value:
        node.nodeType === 1
          ? Array.from(node.attributes, (a) => `${a.name}="${a.value}"`).join(
              "\n",
            )
          : node.data || "",
      namespace: node.namespaceURI || "",
      node,
    });
    const counts = new Map();
    for (const child of node.childNodes) {
      const key = child.nodeName;
      const index = (counts.get(key) || 0) + 1;
      counts.set(key, index);
      visit(child, `${path}/${key}[${index}]`, depth + 1, id);
    }
  }
  visit(doc.documentElement, `/${doc.documentElement.tagName}[1]`, 0, null);
  return rows;
}
