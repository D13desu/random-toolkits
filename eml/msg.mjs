import { openCompoundFile } from "./cfb.mjs";
import { decompressRTF, rtfText } from "./rtf.mjs";
import {
  parseEML,
  parseHeaders,
  parseAddresses,
  decodeWords,
  MAX_EML_BYTES,
} from "./parser.mjs";
import { enrichInvestigation } from "./investigation.mjs";
const enc = new TextEncoder(),
  hex = (b) => Array.from(b, (v) => v.toString(16).padStart(2, "0")).join("");
async function hash(b) {
  return hex(new Uint8Array(await crypto.subtle.digest("SHA-256", b)));
}
function binary(b) {
  let s = "";
  for (let i = 0; i < b.length; i += 16384)
    s += String.fromCharCode(...b.subarray(i, i + 16384));
  return s;
}
const textHeader = (s) =>
  new TextDecoder().decode(Uint8Array.from(s, (c) => c.charCodeAt(0)));
const cpName = (cp) =>
  ({
    65001: "utf-8",
    1252: "windows-1252",
    932: "shift_jis",
    936: "gbk",
    949: "euc-kr",
    950: "big5",
    28591: "iso-8859-1",
    20127: "windows-1252",
  })[cp] || (cp >= 1250 && cp <= 1258 ? "windows-" + cp : "windows-1252");
function properties(cfb, node, embedded, issue, inheritedCodepage = 1252) {
  const table = node.children.get("__properties_version1.0");
  if (!table) throw Error("Storage has no Outlook MSG property table.");
  const data = cfb.read(table),
    header = node === cfb.root ? 32 : embedded ? 24 : 8;
  if (data.length < header) throw Error("Truncated MAPI property table.");
  if ((data.length - header) % 16)
    issue("MAPI property table has an incomplete trailing record.");
  const fixed = new Map();
  const v = new DataView(data.buffer, data.byteOffset, data.byteLength);
  for (let p = header; p + 16 <= data.length; p += 16) {
    const tag = v.getUint32(p, true),
      id = tag >>> 16,
      type = tag & 65535;
    if (type === 3) fixed.set(id, v.getUint32(p + 8, true));
    else if (type === 11) fixed.set(id, v.getUint16(p + 8, true) !== 0);
    else if (type === 64) fixed.set(id, v.getBigUint64(p + 8, true));
    else if (type === 20) fixed.set(id, v.getBigInt64(p + 8, true));
  }
  const codepage = fixed.get(0x3ffd) || fixed.get(0x3fde) || inheritedCodepage;
  const stream = (id, type) =>
    node.children.get(
      `__substg1.0_${id.toString(16).padStart(4, "0")}${type.toString(16).padStart(4, "0")}`,
    );
  const decode = (b, encoding) => {
    try {
      return new TextDecoder(encoding, { fatal: true }).decode(b);
    } catch {
      issue(
        "Invalid " +
          encoding +
          " text was decoded with replacement characters.",
      );
      return new TextDecoder(encoding).decode(b);
    }
  };
  const str = (id, limit = 2 * 1024 * 1024) => {
    for (const type of [31, 30]) {
      const entry = stream(id, type);
      if (entry) {
        const bytes = cfb.read(entry);
        if (bytes.length > limit)
          issue(
            "Property 0x" + id.toString(16) + " exceeds its preview limit.",
          );
        return decode(
          bytes.subarray(0, limit),
          type === 31 ? "utf-16le" : cpName(codepage),
        ).replace(/\0+$/, "");
      }
    }
    return "";
  };
  const time = (id) => {
    const value = fixed.get(id);
    if (typeof value !== "bigint" || value === 0n) return null;
    const ms = value / 10000n - 11644473600000n;
    return ms > 8640000000000000n || ms < -8640000000000000n
      ? "Outside Date range"
      : new Date(Number(ms)).toISOString();
  };
  return { fixed, stream, str, time, codepage, decode };
}
export async function parseMSG(input, { name = "message.msg" } = {}) {
  const bytes = input instanceof Uint8Array ? input : new Uint8Array(input);
  if (bytes.length > MAX_EML_BYTES)
    throw Error("Open an MSG file up to 25 MiB.");
  const cfb = openCompoundFile(bytes),
    source = { name, size: bytes.length, sha256: await hash(bytes) };
  async function analyse(node, path, embedded = false, childName = name) {
    const issues = [],
      issue = (t) => {
        if (issues.length < 100 && !issues.includes(t)) issues.push(t);
      },
      p = properties(cfb, node, embedded, issue);
    const sender = {
      name: p.str(0x0c1a, 16384),
      addressType: p.str(0x0c1e, 1024),
      address: p.str(0x0c1f, 16384),
      smtp: p.str(0x5d01, 16384),
    };
    const represented = {
      name: p.str(0x0042, 16384),
      addressType: p.str(0x0064, 1024),
      address: p.str(0x0065, 16384),
      smtp: p.str(0x5d02, 16384),
    };
    const recipients = [];
    for (const entry of [...node.children.values()]
      .filter(
        (e) =>
          e.type === 1 && /^__recip_version1\.0_#/.test(e.name.toLowerCase()),
      )
      .sort((a, b) => a.name.localeCompare(b.name))
      .slice(0, 1000)) {
      try {
        const r = properties(cfb, entry, false, issue, p.codepage);
        recipients.push({
          name: r.str(0x3001, 16384),
          addressType: r.str(0x3002, 1024),
          address: r.str(0x3003, 16384),
          smtp: r.str(0x39fe, 16384),
          recipientType: r.fixed.get(0x0c15) || 0,
        });
      } catch (e) {
        issue("Recipient " + entry.name + ": " + e.message);
      }
    }
    let transport = p.str(0x007d, 256 * 1024),
      preserved = [],
      transportUsable = true;
    for (const type of [31, 30])
      if (p.stream(0x007d, type)?.size > 256 * 1024) transportUsable = false;
    if (transport && transportUsable)
      try {
        preserved = parseHeaders(
          binary(enc.encode(transport + "\r\n\r\n")),
        ).headers;
      } catch (e) {
        issue("Preserved internet headers could not be parsed: " + e.message);
        transportUsable = false;
      }
    if (!transportUsable) preserved = [];
    const bodies = [];
    const plain = p.str(0x1000);
    if (plain)
      bodies.push({
        kind: "plain",
        type: "text/plain",
        text: plain,
        property: "PidTagBody (0x1000)",
      });
    const htmlText = p.str(0x1013);
    if (htmlText)
      bodies.push({
        kind: "html",
        type: "text/html",
        text: htmlText,
        property: "PidTagHtml (0x1013)",
      });
    else if (p.stream(0x1013, 258)) {
      const raw = cfb.read(p.stream(0x1013, 258));
      if (raw.length > 2 * 1024 * 1024)
        issue(
          "HTML property exceeds 2 MiB; only the first 2 MiB are analysed.",
        );
      let encoding = cpName(p.codepage);
      const head = binary(raw.subarray(0, 1024)),
        decl = /charset\s*=\s*["']?([\w-]+)/i.exec(head)?.[1];
      if (decl)
        try {
          new TextDecoder(decl);
          encoding = decl;
        } catch {
          issue("HTML charset is unsupported; using the message codepage.");
        }
      if (raw[0] === 255 && raw[1] === 254) encoding = "utf-16le";
      else if (raw[0] === 239 && raw[1] === 187 && raw[2] === 191)
        encoding = "utf-8";
      bodies.push({
        kind: "html",
        type: "text/html",
        text: p.decode(raw.subarray(0, 2 * 1024 * 1024), encoding),
        property: "PidTagHtml binary (0x1013)",
      });
    }
    if (p.stream(0x1009, 258))
      try {
        const decoded = rtfText(decompressRTF(cfb.read(p.stream(0x1009, 258))));
        bodies.push({
          kind: "rtf",
          type: "text/plain",
          text: decoded.text,
          rtf: decoded.source,
          property: "PidTagRtfCompressed (0x1009)",
        });
        issue(decoded.note);
      } catch (e) {
        issue("RTF body unavailable: " + e.message);
      }
    const safeHeaders = preserved
      .filter(
        (h) =>
          ![
            "content-type",
            "content-transfer-encoding",
            "mime-version",
          ].includes(h.name.toLowerCase()),
      )
      .map((h) => textHeader(h.raw))
      .join("\r\n");
    const boundary = "d0xd-msg-body-" + source.sha256.slice(0, 24),
      mime = bodies.length
        ? bodies
            .map(
              (b) =>
                "--" +
                boundary +
                "\r\nContent-Type: " +
                b.type +
                "; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n" +
                btoa(binary(enc.encode(b.text))) +
                "\r\n",
            )
            .join("") +
          "--" +
          boundary +
          "--\r\n"
        : "--" + boundary + "--\r\n";
    // This transient MIME envelope is only a shared body-analysis adapter. It is
    // never presented as preserved transport evidence or offered as an original.
    const analysis = await parseEML(
      enc.encode(
        safeHeaders +
          '\r\nMIME-Version: 1.0\r\nContent-Type: multipart/alternative; boundary="' +
          boundary +
          '"\r\n\r\n' +
          mime,
      ),
      { name: childName },
    );
    const r = analysis.report;
    analysis.payloads.clear();
    analysis.nested = new Map();
    const address = (item) => {
      const value =
        item.smtp ||
        (item.addressType.toUpperCase() === "SMTP" ? item.address : "");
      return value
        ? parseAddresses(
            binary(
              enc.encode(
                (item.name
                  ? '"' + item.name.replace(/["\\\r\n]/g, " ") + '" '
                  : "") +
                  "<" +
                  value.replace(/[<>\r\n]/g, "") +
                  ">",
              ),
            ),
          )
        : [];
    };
    const has = (name) => preserved.some((h) => h.name.toLowerCase() === name);
    const fieldSources = {};
    for (const key of ["subject", "from", "to", "cc", "date", "messageId"])
      fieldSources[key] = "Preserved internet header";
    if (!has("subject")) {
      r.subject = p.str(0x0037, 65536) || p.str(0x0e1d, 65536);
      fieldSources.subject = "MSG Subject property";
    }
    if (!has("from")) {
      r.from = address(represented);
      if (!r.from.length) r.from = address(sender);
      if (!r.from.length && (represented.name || sender.name))
        r.from = [
          { name: represented.name || sender.name, address: "", domain: "" },
        ];
      fieldSources.from =
        "MSG sender/representing property (not a preserved From header)";
    }
    for (const [key, type] of [
      ["to", 1],
      ["cc", 2],
    ])
      if (!has(key)) {
        r[key] = recipients
          .filter((rec) => rec.recipientType === type)
          .flatMap(address);
        fieldSources[key] = "MSG recipient properties";
      }
    if (!has("date")) {
      r.date = r.dateUTC = p.time(0x0039) || p.time(0x0e06) || "";
      fieldSources.date =
        "MSG submission/delivery property (not a Date header)";
    }
    if (!has("message-id")) {
      r.messageId = p.str(0x1035, 16384);
      fieldSources.messageId = "MSG Internet Message-ID property";
    }
    r.format = "msg";
    r.file = childName;
    r.size = embedded ? null : source.size;
    r.sha256 = embedded ? null : source.sha256;
    r.originalAvailable = !embedded;
    r.headers = preserved.map((h, i) => ({
      id: "header-" + (i + 1),
      name: h.name,
      value: decodeWords(h.value),
      raw: textHeader(h.raw),
    }));
    r.rawHeaders = transport || "Not preserved in this MSG file.";
    const idMap = new Map();
    r.bodies.forEach((body, i) => {
      const entry = bodies[i];
      if (!entry) return;
      idMap.set(body.id, "msg-" + entry.kind);
      body.id = "msg-" + entry.kind;
      body.property = entry.property;
      if (entry.kind === "rtf") {
        body.type = "text/rtf";
        body.rtf = entry.rtf.slice(0, 200000);
        if (entry.rtf.length > 200000) body.truncated = true;
      }
    });
    for (const link of r.links)
      if (idMap.has(link.part)) link.part = idMap.get(link.part);
    r.parts = [
      {
        id: "msg-root",
        type: "application/vnd.ms-outlook",
        encoding: "CFB/MAPI",
        size: r.size,
        decoded: true,
      },
      ...r.bodies.map((body) => ({
        id: body.id,
        type: body.type,
        charset: body.charset,
        encoding: "MSG property",
        size: enc.encode(body.text).length,
        decoded: true,
        filename: "",
        disposition: "",
      })),
    ];
    r.attachments = [];
    const attachNodes = [...node.children.values()]
      .filter(
        (e) =>
          e.type === 1 && /^__attach_version1\.0_#/.test(e.name.toLowerCase()),
      )
      .sort((a, b) => a.name.localeCompare(b.name));
    if (attachNodes.length > 200)
      issue("Only the first 200 MSG attachments are inspected.");
    for (const [index, entry] of attachNodes.slice(0, 200).entries())
      try {
        const a = properties(cfb, entry, false, issue, p.codepage),
          id = "msg-attachment-" + index,
          filename =
            a.str(0x3707, 2048) ||
            a.str(0x3704, 2048) ||
            a.str(0x3001, 2048) ||
            "attachment-" + index + ".bin",
          method = a.fixed.get(0x3705) || 0,
          contentId = a.str(0x3712, 2048),
          part = {
            id,
            filename,
            type: a.str(0x370e, 2048) || "application/octet-stream",
            contentId,
            disposition: contentId ? "inline" : "attachment",
            encoding: "MSG property",
            attachmentMethod: method,
            size: null,
            decoded: false,
            sha256: null,
            inspectable: false,
          };
        const data = a.stream(0x3701, 258),
          nested = entry.children.get("__substg1.0_3701000d");
        if (method === 5 && nested?.type === 1) {
          part.type = "application/vnd.ms-outlook";
          part.inspectable = true;
          part.embeddedStorage = true;
          analysis.nested.set(id, () =>
            analyse(
              nested,
              path + "/" + entry.name + "/__substg1.0_3701000D",
              true,
              /\.msg$/i.test(filename) ? filename : filename + ".msg",
            ),
          );
        } else if (data && [0, 1, 6].includes(method)) {
          const value = cfb.read(data);
          part.size = value.length;
          part.decoded = true;
          part.sha256 = await hash(value);
          part.inspectable =
            /\.(?:eml|msg)$/i.test(filename) || part.type === "message/rfc822";
          analysis.payloads.set(id, value);
        } else
          issue(
            "Attachment " +
              filename +
              " is a reference or unsupported storage object; it was not resolved.",
          );
        r.attachments.push(part);
        r.parts.push({ ...part });
      } catch (e) {
        issue("Attachment " + entry.name + ": " + e.message);
      }
    r.msg = {
      messageClass: p.str(0x001a, 16384),
      sender,
      sentRepresenting: represented,
      recipients,
      displayTo: p.str(0x0e04, 16384),
      displayCc: p.str(0x0e03, 16384),
      submissionTime: p.time(0x0039),
      deliveryTime: p.time(0x0e06),
      creationTime: p.time(0x3007),
      modificationTime: p.time(0x3008),
      messageFlags: p.fixed.get(0x0e07) ?? null,
      importance: p.fixed.get(0x0017) ?? null,
      codepage: p.codepage,
      preservedInternetHeaders: preserved.length > 0,
      transportHeadersComplete: transportUsable,
      fieldSources,
      storagePath: path,
      sourceContainer: source,
      embeddedStorage: embedded,
    };
    r.evidenceNote = preserved.length
      ? "Internet headers below were preserved in MSG; Outlook properties are shown separately and may disagree. MSG bodies are property values, not the original transport MIME byte stream."
      : "Original internet headers were not preserved or could not be parsed. Authentication results and original Received routing are unavailable; Outlook properties are not a substitute.";
    r.rawPreview =
      "Binary Outlook MSG container. No raw MIME source is implied.\n\n" +
      JSON.stringify(r.msg, null, 2);
    r.rawTruncated = false;
    r.sourceNote = embedded
      ? "Embedded MSG storage has no standalone original byte stream. The parent container hash and storage path identify its source."
      : "Original download preserves the exact MSG bytes. The source preview lists decoded MAPI metadata, not an EML reconstruction.";
    r.issues = [
      ...r.issues.filter(
        (t) => !(t === "From header is missing or empty." && !has("from")),
      ),
      ...issues,
    ].slice(0, 100);
    r.issueCount = r.issues.length;
    // Drop envelope-derived generic cues; recompute identity/link cues from the
    // retained properties and explicitly scoped evidence instead.
    r.cues = r.cues.filter(
      (c) =>
        !c.includes("Reply-To domain") && !c.includes("Return-Path domain"),
    );
    enrichInvestigation(r, {
      parseAddresses: (value) => parseAddresses(binary(enc.encode(value))),
      issue: (t) => {
        if (r.issues.length < 100) r.issues.push(t);
      },
    });
    r.issueCount = r.issues.length;
    return analysis;
  }
  return analyse(cfb.root, "Root Entry");
}
