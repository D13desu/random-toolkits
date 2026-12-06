const text = (value, limit = 16384) =>
  typeof value === "string" ? value.slice(0, limit) : "";
const number = (value) =>
  typeof value === "number" && Number.isFinite(value) && value >= 0
    ? value
    : null;
export const sensitiveName = (name) =>
  /authorization|cookie|password|passwd|secret|token|api[-_]?key|credential|session|signature|^sig$|^code$|saml|ticket/i.test(
    name,
  );
export function redactUrl(value) {
  try {
    const url = new URL(value);
    if (!["http:", "https:", "ws:", "wss:"].includes(url.protocol))
      return "[non-web URL hidden]";
    if (url.username) url.username = "REDACTED";
    if (url.password) url.password = "REDACTED";
    for (const key of [...url.searchParams.keys()])
      if (sensitiveName(key)) url.searchParams.set(key, "REDACTED");
    if (url.hash) url.hash = "#REDACTED";
    return url.href;
  } catch {
    return "[invalid URL hidden]";
  }
}
function headers(value) {
  return Array.isArray(value)
    ? value
        .slice(0, 1000)
        .filter((x) => x && typeof x.name === "string")
        .map((x) => ({ name: text(x.name, 256), value: text(x.value) }))
    : [];
}
export function parseHar(source) {
  if (new TextEncoder().encode(source).length > 50 * 1024 * 1024)
    throw Error("HAR exceeds 50 MiB.");
  const data = JSON.parse(source);
  if (!data?.log || !Array.isArray(data.log.entries))
    throw Error("Expected a HAR object with log.entries.");
  if (data.log.entries.length > 50000)
    throw Error("HAR exceeds 50,000 requests.");
  const entries = [],
    warnings = [];
  let skipped = 0,
    headerLimits = 0;
  for (const [index, entry] of data.log.entries.entries()) {
    if (
      !entry ||
      typeof entry.request?.url !== "string" ||
      !entry.response ||
      typeof entry.response.status !== "number"
    ) {
      skipped++;
      continue;
    }
    const req = entry.request,
      res = entry.response,
      requestHeaders = headers(req.headers),
      responseHeaders = headers(res.headers);
    if ((req.headers?.length || 0) > 1000 || (res.headers?.length || 0) > 1000)
      headerLimits++;
    const timings = {};
    for (const key of [
      "blocked",
      "dns",
      "connect",
      "ssl",
      "send",
      "wait",
      "receive",
    ])
      timings[key] = number(entry.timings?.[key]);
    const knownPhases = Object.entries(timings).filter(
      ([key, value]) => key !== "ssl" && value !== null,
    );
    const reportedTime = number(entry.time);
    const time =
      reportedTime ??
      (knownPhases.length
        ? number(knownPhases.reduce((sum, [, value]) => sum + value, 0))
        : null);
    const durationSource =
      reportedTime !== null
        ? "Capture-reported total"
        : time !== null
          ? "Sum of known phases (may be partial)"
          : "Unavailable";
    const parsedDate = Date.parse(entry.startedDateTime),
      start = Number.isFinite(parsedDate) ? parsedDate : null;
    const query = Array.isArray(req.queryString)
      ? req.queryString
          .slice(0, 1000)
          .map((x) => ({ name: text(x?.name, 256), value: text(x?.value) }))
      : [];
    const cookies = (value) =>
      Array.isArray(value)
        ? value.slice(0, 1000).map((c) => ({
            name: text(c?.name, 256),
            value: text(c?.value),
            domain: text(c?.domain, 512),
            path: text(c?.path, 512),
            httpOnly: c?.httpOnly === true,
            secure: c?.secure === true,
          }))
        : [];
    const requestCookies = cookies(req.cookies),
      responseCookies = cookies(res.cookies),
      sensitive = [];
    for (const [side, list] of [
      ["Request", requestHeaders],
      ["Response", responseHeaders],
    ])
      for (const header of list)
        if (sensitiveName(header.name))
          sensitive.push(`${side} header: ${header.name}`);
    let host = "",
      urlCredentials = false,
      urlQuerySensitive = false;
    try {
      const url = new URL(req.url);
      host = url.host;
      urlCredentials = !!(url.username || url.password);
      for (const key of url.searchParams.keys())
        if (sensitiveName(key)) urlQuerySensitive = true;
    } catch {}
    if (urlCredentials) sensitive.push("URL credentials");
    if (urlQuerySensitive || query.some((q) => sensitiveName(q.name)))
      sensitive.push("Sensitive query parameter");
    if (requestCookies.length || responseCookies.length)
      sensitive.push("Cookie values");
    if (req.postData) sensitive.push("Request body / form data");
    const bodySize = number(res.bodySize),
      headerSize = number(res.headersSize),
      transfer =
        number(res._transferSize) ??
        (bodySize !== null && headerSize !== null
          ? bodySize + headerSize
          : null);
    const redirect =
      text(res.redirectURL) ||
      responseHeaders.find((h) => h.name.toLowerCase() === "location")?.value ||
      "";
    entries.push({
      id: index + 1,
      method: text(req.method, 32),
      url: text(req.url, 32768),
      host,
      status: res.status,
      statusText: text(res.statusText, 256),
      start,
      time,
      durationSource,
      timings,
      transferBytes: transfer,
      contentBytes: number(res.content?.size),
      mimeType: text(res.content?.mimeType, 512),
      serverIP: text(entry.serverIPAddress, 128),
      httpVersion: text(res.httpVersion, 128),
      redirect,
      requestHeaders,
      responseHeaders,
      query,
      requestCookies,
      responseCookies,
      postData: req.postData
        ? {
            mimeType: text(req.postData.mimeType, 256),
            text: text(req.postData.text, 65536),
            params: Array.isArray(req.postData.params)
              ? req.postData.params.slice(0, 1000).map((p) => ({
                  name: text(p?.name, 256),
                  value: text(p?.value),
                }))
              : [],
            truncated:
              typeof req.postData.text === "string" &&
              req.postData.text.length > 65536,
          }
        : null,
      sensitive: [...new Set(sensitive)],
    });
  }
  if (skipped) warnings.push(`${skipped} malformed entries skipped.`);
  if (headerLimits)
    warnings.push(
      `${headerLimits} entries had header lists truncated to 1,000 per side.`,
    );
  const starts = entries.map((e) => e.start).filter((x) => x !== null),
    origin = starts.length ? Math.min(...starts) : null;
  for (const entry of entries)
    entry.relativeStart =
      origin !== null && entry.start !== null ? entry.start - origin : null;
  const summary = {
    requests: entries.length,
    errors: entries.filter((e) => e.status >= 400 || e.status === 0).length,
    redirects: entries.filter((e) => e.status >= 300 && e.status < 400).length,
    sensitiveRequests: entries.filter((e) => e.sensitive.length).length,
    knownTransferBytes: entries.reduce((n, e) => n + (e.transferBytes ?? 0), 0),
    unknownTransferRequests: entries.filter((e) => e.transferBytes === null)
      .length,
    startedAt: origin === null ? null : new Date(origin).toISOString(),
    duration: entries.reduce(
      (n, e) => Math.max(n, (e.relativeStart ?? 0) + (e.time ?? 0)),
      0,
    ),
  };
  if (entries.some((e) => e.start === null))
    warnings.push(
      "Some request timestamps are missing or invalid; their timeline position is unavailable.",
    );
  warnings.push(
    "Response bodies are omitted. Request-body previews are limited to 64 KiB; header/value and list limits apply. Authentication/cookie findings are presence checks, not a compromise verdict.",
  );
  return { kind: "har", summary, entries, warnings };
}
export function harEntryView(entry, reveal = false) {
  if (reveal) return entry;
  const clone = structuredClone(entry);
  clone.url = redactUrl(clone.url);
  if (clone.redirect)
    clone.redirect = redactUrl(new URLOrText(clone.redirect, entry.url).value);
  for (const list of [clone.requestHeaders, clone.responseHeaders])
    for (const h of list) {
      if (sensitiveName(h.name)) h.value = "[REDACTED]";
      else if (/^(location|referer|referrer)$/i.test(h.name))
        h.value = redactUrl(new URLOrText(h.value, entry.url).value);
    }
  for (const item of clone.query)
    if (sensitiveName(item.name)) item.value = "[REDACTED]";
  for (const item of [...clone.requestCookies, ...clone.responseCookies])
    item.value = "[REDACTED]";
  if (clone.postData)
    clone.postData = {
      mimeType: clone.postData.mimeType,
      note: "Request body hidden. Enable sensitive details to inspect it locally.",
    };
  return clone;
}
class URLOrText {
  constructor(value, base) {
    try {
      this.value = new URL(value, base).href;
    } catch {
      this.value = value;
    }
  }
}
