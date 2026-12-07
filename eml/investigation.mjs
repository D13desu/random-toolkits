// Evidence-only enrichment. No DNS, reputation services, HTML rendering or I/O.
const asciiHost = (value) => {
  try {
    return new URL(value).hostname.toLowerCase().replace(/\.$/, "");
  } catch {
    return "";
  }
};
const shownUrl = (value) =>
  /^(?:https?:\/\/|www\.)\S+$/i.test(value.trim())
    ? (/^www\./i.test(value.trim()) ? "https://" : "") + value.trim()
    : "";
const related = (a, b) => a === b || a.endsWith("." + b) || b.endsWith("." + a);
const baseDisplayHost = (host) => host.replace(/^www\./, "");
const lookalikes = Object.freeze({
  А: "A",
  а: "a",
  В: "B",
  Е: "E",
  е: "e",
  К: "K",
  М: "M",
  Н: "H",
  О: "O",
  о: "o",
  Р: "P",
  р: "p",
  С: "C",
  с: "c",
  Т: "T",
  Х: "X",
  х: "x",
  У: "Y",
  у: "y",
  і: "i",
  І: "I",
  ј: "j",
  Ј: "J",
  Ѕ: "S",
  ѕ: "s",
  ԁ: "d",
  ӏ: "l",
  Α: "A",
  Β: "B",
  Ε: "E",
  Ζ: "Z",
  Η: "H",
  Ι: "I",
  Κ: "K",
  Μ: "M",
  Ν: "N",
  Ο: "O",
  Ρ: "P",
  Τ: "T",
  Υ: "Y",
  Χ: "X",
  ο: "o",
  ρ: "p",
  ι: "i",
  ν: "v",
});
function script(character) {
  return /\p{Script=Latin}/u.test(character)
    ? "Latin"
    : /\p{Script=Cyrillic}/u.test(character)
      ? "Cyrillic"
      : /\p{Script=Greek}/u.test(character)
        ? "Greek"
        : /\p{L}/u.test(character)
          ? "Other letters"
          : /\p{Cf}/u.test(character)
            ? "Format control"
            : "Common";
}
export function inspectName(value) {
  const characters = [...value].slice(0, 256).map((character) => ({
    character,
    code:
      "U+" +
      character.codePointAt(0).toString(16).toUpperCase().padStart(4, "0"),
    script: script(character),
    latinLookalike: lookalikes[character] || "",
  }));
  const scripts = [
    ...new Set(
      characters
        .map((c) => c.script)
        .filter((s) => !["Common", "Format control"].includes(s)),
    ),
  ];
  const flagged =
    (scripts.includes("Latin") &&
      (scripts.includes("Cyrillic") || scripts.includes("Greek"))) ||
    characters.some((c) => c.script === "Format control");
  return {
    displayName: value.slice(0, 2000),
    visibleName: characters
      .map((c) =>
        c.script === "Format control" ? "[" + c.code + "]" : c.character,
      )
      .join(""),
    scripts,
    characters,
    flagged,
    lookalikePreview: characters
      .map((c) =>
        c.script === "Format control"
          ? "[" + c.code + "]"
          : c.latinLookalike || c.character,
      )
      .join(""),
    limited: [...value].length > 256,
  };
}
export function receivedIPs(raw) {
  // Inspect the connecting `from` clause, never a queue ID, date or `by` host.
  const clause = /\bfrom\s+([\s\S]*?)(?=\s+by\s|$)/i.exec(raw)?.[1] || "",
    ips = new Set();
  const ipv4 = (s) =>
    /^(?:0|[1-9]\d{0,2})(?:\.(?:0|[1-9]\d{0,2})){3}$/.test(s) &&
    s.split(".").every((n) => Number(n) <= 255);
  for (const match of clause.matchAll(/\b(?:\d{1,3}\.){3}\d{1,3}\b/g)) {
    const before = clause[match.index - 1] || "",
      after = clause[match.index + match[0].length] || "";
    if (!/[\w.:-]/.test(before) && !/[\w.:-]/.test(after) && ipv4(match[0]))
      ips.add(match[0]);
  }
  for (const match of clause.matchAll(/\[(?:IPv6:)?([^\]\s]+)\]/gi)) {
    const value = match[1];
    if (ipv4(value)) ips.add(value);
    else if (value.includes(":"))
      try {
        const host = new URL("http://[" + value + "]/").hostname;
        if (host.startsWith("[")) ips.add(host.slice(1, -1));
      } catch {}
  }
  return [...ips];
}
export function defang(value, type = "") {
  let result = String(value);
  if (type === "sha256") return result;
  result = result
    .replace(/\bhttps:/gi, "hxxps:")
    .replace(/\bhttp:/gi, "hxxp:")
    .replace(/\bmailto:/gi, "mailto[:]")
    .replace(/\[\.\]|\./g, (s) => (s === "." ? "[.]" : s))
    .replace(/\[@\]|@/g, (s) => (s === "@" ? "[@]" : s));
  if (type === "ip" && result.includes(":"))
    result = result.replace(/:/g, "[:]");
  return result;
}
function partRef(part, line, quote, mode = "text") {
  return {
    kind: "part",
    part,
    line,
    quote: String(quote).slice(0, 2000),
    mode,
  };
}
function headerRef(report, name) {
  const header = report.headers.find(
    (h) => h.name.toLowerCase() === name.toLowerCase(),
  );
  return header ? { kind: "header", id: header.id, name: header.name } : report.format === 'msg' ? {kind:'mapi',property:name} : null;
}
function forwarded(report, parseAddresses) {
  const blocks = [],
    dedup = new Map();
  let limited = false;
  for (const body of report.bodies) {
    const lines = body.text.split(/\r?\n/);
    for (let i = 0; i < lines.length; i++) {
      const marker = lines[i].replace(/^\s*>\s?/, "").trim();
      if (
        !/^(?:[-_ ]*(?:forwarded message|mensaje reenviado|original message|mensaje original)[-_ :]*|begin forwarded message:)$/i.test(
          marker,
        )
      )
        continue;
      const fields = {};
      let last = "",
        started = false,
        blank = 0;
      for (let n = i + 1; n < Math.min(lines.length, i + 22); n++) {
        const raw = lines[n].replace(/^\s*>\s?/, ""),
          line = raw.trim();
        if (!line) {
          if (started) break;
          if (++blank > 3) break;
          continue;
        }
        const match =
          /^(From|De|Date|Fecha|Sent|Enviado|Subject|Asunto|To|Para|Cc)\s*:\s*(.*)$/i.exec(
            line,
          );
        if (match) {
          started = true;
          last = {
            from: "from",
            de: "from",
            date: "date",
            fecha: "date",
            sent: "date",
            enviado: "date",
            subject: "subject",
            asunto: "subject",
            to: "to",
            para: "to",
            cc: "cc",
          }[match[1].toLowerCase()];
          if (!fields[last]) fields[last] = match[2].slice(0, 8192);
        } else if (last && /^\s/.test(raw))
          fields[last] = (fields[last] + " " + line).slice(0, 8192);
        else break;
      }
      if (!fields.from || (!fields.subject && !fields.date)) continue;
      const key = JSON.stringify(fields),
        evidence = partRef(body.id, i + 1, lines.slice(i, i + 8).join("\n"));
      if (dedup.has(key)) {
        const existing = dedup.get(key);
        if (existing.evidence.length < 20) existing.evidence.push(evidence);
        else limited = true;
        continue;
      }
      if (blocks.length >= 20) {
        limited = true;
        continue;
      }
      let from = [];
      try {
        from = parseAddresses(fields.from);
      } catch {}
      const block = {
        id: "forward-" + (blocks.length + 1),
        fields,
        from,
        scope: "Unverified quoted body claims; not original message headers",
        evidence: [evidence],
      };
      blocks.push(block);
      dedup.set(key, block);
    }
  }
  return { blocks, limited };
}
export function enrichInvestigation(
  report,
  { parseAddresses, issue = () => {} },
) {
  let findingCount = 0;
  const findings = [],
    add = (code, title, detail, evidence = []) => {
      findingCount++;
      const finding = {
        id: "finding-" + findingCount,
        code,
        title,
        detail,
        evidence: evidence.filter(Boolean),
      };
      if (findings.length < 100) findings.push(finding);
      return finding;
    };
  const forward = forwarded(report, parseAddresses),
    isForward = forward.blocks.length > 0;
  let scope = isForward
    ? "The available authentication and Received headers describe the outer forwarding message. They do not authenticate the original message quoted in its body. Original delivery headers are not available in these inline quotes."
    : "Authentication and routing are unverified claims in the available outer-message headers; no DNS or cryptographic verification was performed.";
  if(report.format==='msg'&&!report.msg?.preservedInternetHeaders)scope='Internet authentication headers and original Received routing were not preserved in this MSG. MAPI properties do not establish SPF, DKIM or DMARC results. '+scope;
  if (isForward)
    add(
      "INLINE_FORWARD",
      "Inline forwarded message detected",
      `${forward.blocks.length} distinct quoted forward block(s) found. Sender, subject and date below are unverified body claims.`,
      forward.blocks.flatMap((b) => b.evidence).slice(0, 4),
    );
  const unicodeNames = [],
    identities = [];
  for (const [key, name] of [
    ["from", "From"],
    ["replyTo", "Reply-To"],
  ])
    for (const address of report[key])
      identities.push({
        scope: report.format==='msg'&&!report.headers.some(h=>h.name.toLowerCase()===name.toLowerCase())?'MSG '+name+' property':"Outer " + name,
        address,
        evidence: [headerRef(report, name)],
      });
  for (const block of forward.blocks)
    for (const address of block.from)
      identities.push({
        scope: "Quoted sender " + block.id,
        address,
        evidence: block.evidence,
      });
  for (const identity of identities.slice(0, 200)) {
    const info = inspectName(identity.address.name);
    if (!info.flagged) continue;
    const item = {
      ...info,
      scope: identity.scope,
      address: identity.address.address,
      evidence: identity.evidence,
    };
    if (unicodeNames.length < 100) unicodeNames.push(item);
    add(
      "UNICODE_NAME",
      "Mixed-script or hidden-character display name",
      `${identity.scope}: “${info.visibleName}” uses ${info.scripts.join(", ")}${info.characters.some((c) => c.script === "Format control") ? " and format controls" : ""}. Latin-lookalike preview: “${info.lookalikePreview}”. This is a review cue, not proof of impersonation.`,
      identity.evidence,
    );
  }
  const groups = new Map(),
    comparisons = [],
    displayedHosts = new Map();
  report.links.forEach((link, index) => {
    link.id = "link-" + (index + 1);
    link.kind =
      link.source === "text"
        ? "mention"
        : link.source.startsWith("header ")
          ? "header"
          : link.source === "a[href]" || link.source.includes("action]")
            ? "destination"
            : "resource";
    const evidence =
      link.part === "headers"
        ? headerRef(report, link.source.slice(7))
        : partRef(
            link.part,
            null,
            link.label ? `${link.label} → ${link.url}` : link.url,
            link.kind === "mention" ? "text" : "html",
          );
    const key = link.kind + "\0" + link.normalized;
    let group = groups.get(key);
    if (!group) {
      group = {
        id: "reference-" + (groups.size + 1),
        kind: link.kind,
        url: link.url,
        normalized: link.normalized,
        host: link.host,
        scheme: link.scheme,
        labels: [],
        notes: [],
        occurrences: 0,
        evidence: [],
      };
      groups.set(key, group);
    }
    group.occurrences++;
    if (link.label && !group.labels.includes(link.label))
      group.labels.push(link.label);
    for (const note of link.notes)
      if (!group.notes.includes(note)) group.notes.push(note);
    if (group.evidence.length < 20) group.evidence.push(evidence);
    const displayed = shownUrl(link.label),
      host = asciiHost(displayed);
    if (link.kind === "destination" && host) {
      if (!displayedHosts.has(host)) displayedHosts.set(host, evidence);
      if (host !== link.host && /^https?$/.test(link.scheme)) {
        const item = {
          displayed: link.label,
          displayedHost: host,
          destination: link.url,
          destinationHost: link.host,
          part: link.part,
          evidence,
        };
        if (
          !comparisons.some(
            (c) =>
              c.displayed === item.displayed &&
              c.destination === item.destination,
          )
        )
          comparisons.push(item);
      }
    }
  });
  for (const c of comparisons.slice(0, 30))
    add(
      "LINK_MISMATCH",
      "Displayed URL differs from its destination",
      `${c.displayed} → ${c.destination}. Displayed host: ${c.displayedHost}; actual host: ${c.destinationHost}. No destination was contacted.`,
      [c.evidence],
    );
  const identityComparisons = [];
  for (const identity of identities)
    for (const [displayHost, evidence] of displayedHosts) {
      const senderDomain = identity.address.domain
          .toLowerCase()
          .replace(/\.$/, ""),
        displayBase = baseDisplayHost(displayHost);
      if (
        !senderDomain ||
        senderDomain.startsWith("[") ||
        related(senderDomain, displayBase)
      )
        continue;
      if (identityComparisons.length >= 50) break;
      identityComparisons.push({
        scope: identity.scope,
        displayName: identity.address.name,
        senderDomain,
        displayedHost: displayHost,
        relationship: "Different DNS domains (no ownership inference)",
        evidence: [...identity.evidence, evidence].filter(Boolean),
      });
    }
  for (const c of identityComparisons.slice(0, 10))
    add(
      "IDENTITY_DOMAIN_DIFFERENCE",
      "Sender domain differs from a displayed website domain",
      `${c.scope}: ${c.senderDomain} versus displayed ${c.displayedHost}. Differences can be legitimate for mailing services or quoted text; domains and claimed brands were not ownership-verified.`,
      c.evidence,
    );
  let indicatorsLimited = false;
  const indicators = new Map();
  function indicator(type, value, role, evidence) {
    if (!value) return;
    const key =
      type +
      "\0" +
      (["domain", "ip", "sha256"].includes(type) ? value.toLowerCase() : value);
    let item = indicators.get(key);
    if (!item) {
      if (indicators.size >= 2500) {
        indicatorsLimited = true;
        return;
      }
      item = { type, value, roles: [], evidence: [] };
      indicators.set(key, item);
    }
    if (!item.roles.includes(role)) item.roles.push(role);
    if (
      evidence &&
      item.evidence.length < 20 &&
      !item.evidence.some((e) => JSON.stringify(e) === JSON.stringify(evidence))
    )
      item.evidence.push(evidence);
  }
  for (const ref of groups.values()) {
    const evidence = ref.evidence[0];
    if (/^https?$/.test(ref.scheme))
      indicator("url", ref.normalized, ref.kind, evidence);
    else if (ref.scheme === "mailto") {
      const address = ref.url.slice(7).split("?")[0];
      indicator("email", address, ref.kind, evidence);
    }
    if (ref.host) indicator("domain", ref.host, ref.kind, evidence);
  }
  for (const identity of identities) {
    indicator(
      "email",
      identity.address.address,
      identity.scope,
      identity.evidence[0],
    );
    indicator(
      "domain",
      identity.address.domain,
      identity.scope,
      identity.evidence[0],
    );
  }
  const received = report.headers.filter(
    (h) => h.name.toLowerCase() === "received",
  );
  for (const hop of report.hops) {
    hop.headerId = received[hop.headerOrder - 1]?.id;
    for (const ip of hop.ips)
      indicator("ip", ip, "Reported outer-message Received address", {
        kind: "header",
        id: hop.headerId,
        name: "Received",
      });
  }
  indicator("sha256", report.sha256, "Original message hash", { kind: "source" });
  for (const attachment of report.attachments)
    if (attachment.sha256)
      indicator("sha256", attachment.sha256, "Decoded attachment hash", {
        kind: "attachment",
        part: attachment.id,
      });
  const limited =
    forward.limited ||
    identities.length > 200 ||
    findingCount > 100 ||
    indicatorsLimited;
  if (limited)
    issue(
      "Investigation enrichment reached a forward/name/finding/indicator retention limit; inspect the original source for remaining evidence.",
    );
  report.investigation = {
    limited,
    forwarding: {
      detected: isForward,
      subjectHint: /^\s*(?:fwd?|rv|enc):/i.test(report.subject),
      blocks: forward.blocks,
      limited: forward.limited,
    },
    authenticationScope: scope,
    unicodeNames,
    linkComparisons: comparisons,
    identityComparisons,
    references: [...groups.values()],
    findings,
    indicators: [...indicators.values()],
    limitations: [
      "Quoted forward blocks and display names are unverified body claims, not recovered original headers.",
      "Mixed-script/confusable checks use bounded heuristics, not exhaustive Unicode homograph detection.",
      "DNS relationships compare literal hosts and subdomain boundaries; no registrable-domain, ownership, reputation or brand verification is performed.",
      "Enrichment retains 20 distinct forward blocks with 20 source references each, inspects the first 200 sender identities, and keeps up to 100 Unicode-name cues/findings and 2,500 indicators. The copied summary includes the first 50 findings.",
      "Indicators are observed values with roles, not a malicious-only blocking list. Findings and previews can be incomplete when parser limits are reached.",
    ],
  };
  return report.investigation;
}
function sourceLabel(ref) {
  return ref.kind === "header"
    ? `${ref.name} (${ref.id})`
    : ref.kind === "part"
      ? `MIME part ${ref.part}${ref.line ? " · readable line " + ref.line : ""} · ${ref.mode}`
      : ref.kind === "mapi"
          ? 'MSG property '+ref.property
          : ref.kind === "attachment"
        ? `Attachment part ${ref.part}`
        : "Original EML bytes";
}
export function indicatorExport(report) {
  return {
    sourceSha256: report.sha256,
    sourceContainer: report.msg?.sourceContainer ?? null,
    scope:
      "Observed indicators, not a malicious-only list. Values are defanged; evidence references retain their message scope.",
    indicators: report.investigation.indicators.map((i) => ({
      type: i.type,
      value: defang(i.value, i.type),
      roles: i.roles,
      sources: i.evidence.map(sourceLabel),
    })),
  };
}
export function investigationSummary(report) {
  const inv = report.investigation,
    lines = [
      "EMAIL INVESTIGATION · LOCAL ANALYSIS",
      `Subject: ${report.subject}`,
      `Original message SHA-256: ${report.sha256 || "Unavailable for embedded storage"}`,
      `Outer From: ${report.from.map((a) => (a.name ? a.name + " " : "") + "<" + a.address + ">").join(", ") || "(not recorded)"}`,
      `Outer date UTC: ${report.dateUTC || "(not recorded)"}`,
      "",
      inv.authenticationScope,
      "",
    ];
  for (const a of report.authentication.reports.slice(0, 20))
    lines.push(
      "Reported outer authentication (unverified) · " +
        a.server +
        ": " +
        a.methods.map((m) => m.method + "=" + m.result).join(", "),
    );
  for (const hop of report.hops.filter((h) => h.ips.length).slice(0, 40))
    lines.push(
      "Reported outer routing address · " +
        hop.ips.map((ip) => defang(ip, "ip")).join(", ") +
        " · Received (" +
        hop.headerId +
        ")",
    );
  for (const block of inv.forwarding.blocks)
    lines.push(
      `Quoted sender (${block.id}, unverified): ${block.fields.from}`,
      `Quoted subject: ${block.fields.subject || "(not recorded)"}`,
      `Quoted date (unverified): ${block.fields.date || "(not recorded)"}`,
    );
  if (!inv.findings.length)
    lines.push(
      "No listed investigation cues found. This is not a safety verdict.",
    );
  for (const f of inv.findings.slice(0, 50))
    lines.push(
      "",
      `${f.title}: ${f.detail.slice(0, 4000)}`,
      `Evidence: ${f.evidence.map(sourceLabel).join("; ")}`,
    );
  lines.push(
    "",
    `${report.attachments.length} attachment/inline-resource parts; ${inv.references.length} grouped references.`,
    ...inv.limitations,
  );
  const result = lines.join("\n");
  return result
    .replace(/\b(?:https?|hxxps?):\/\/[^\s<>"']+/gi, (s) => defang(s))
    .replace(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi, (s) =>
      defang(s, "email"),
    )
    .replace(
      /\b(?:[\p{L}\d](?:[\p{L}\d-]{0,62}[\p{L}\d])?\.)+[\p{L}]{2,63}\b/gu,
      (s) => defang(s, "domain"),
    );
}
