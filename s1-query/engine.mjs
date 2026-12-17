import { catalog } from './catalog.mjs';
export { catalog };
export const literal = (value) => {
  const text = String(value ?? '');
  if (!text.trim() || text.length > 4096 || /[\x00-\x1f\x7f]/.test(text)) throw Error('Enter 1–4096 characters without control characters.');
  return JSON.stringify(text);
};
function ipAddress(text) {
  if (/^\d{1,3}(\.\d{1,3}){3}$/.test(text)) {
    const parts = text.split('.').map(Number);
    if (parts.every(n => n <= 255)) return parts.join('.');
  } else if (text.includes(':') && /^[0-9a-f:.]+$/i.test(text)) {
    try { return new URL(`http://[${text}]/`).hostname.slice(1, -1); } catch { /* invalid IPv6 */ }
  }
  throw Error('Enter one IPv4 or IPv6 address, without scope or prefix.');
}
function parameter(p, input) {
  const value = String(input ?? '');
  switch (p.Kind) {
    case 'Enum': {
      const match = p.AllowedValues.find(v => v.toLowerCase() === value.toLowerCase());
      if (!match) throw Error(`Choose ${p.AllowedValues.join(', ')}.`);
      return match;
    }
    case 'IP': return ipAddress(value);
    case 'Hash':
      if (!/^(?:[a-f0-9]{32}|[a-f0-9]{40}|[a-f0-9]{64})$/i.test(value)) throw Error('Enter an MD5, SHA-1 or SHA-256 hexadecimal hash.');
      return value.toLowerCase();
    case 'Utc': {
      if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,3})?Z$/.test(value)) throw Error('Use UTC, for example 2026-01-02T10:00:00Z (up to milliseconds).');
      const date = new Date(value);
      if (!Number.isFinite(date.getTime()) || date.toISOString().slice(0, 19) !== value.slice(0, 19)) throw Error('Enter a valid UTC date and time.');
      return date.toISOString();
    }
    case 'Minutes':
      if (!/^\d+$/.test(value) || Number(value) < 1 || Number(value) > 1440) throw Error('Choose 1–1440 minutes on each side.');
      return String(Number(value));
    default: literal(value); return value;
  }
}
export function defaults(id) {
  const snippet = catalog.find(q => q.Id === id);
  if (!snippet) throw Error('Unknown query.');
  return Object.fromEntries(snippet.Parameters.map(p => [p.Name, p.Default]));
}
export function buildQuery({ id, values = {}, view = 'summary', scope = 'none', devices = '', now = Date.now() }) {
  const q = catalog.find(q => q.Id === id);
  if (!q) throw Error('Unknown query.');
  if (!['summary', 'events'].includes(view)) throw Error('Choose Summary or Events.');
  if (!['none', 'names', 'uuids'].includes(scope)) throw Error('Choose a supported device filter.');
  const checked = Object.create(null), replacements = Object.create(null);
  for (const p of q.Parameters) {
    try { checked[p.Name] = parameter(p, values[p.Name] ?? p.Default); }
    catch (e) { throw Error(`${p.Name}: ${e.message}`); }
    replacements[p.Name] = literal(checked[p.Name]);
  }
  if (id === 'domain') replacements.DomainMatch = checked.Match === 'Exact' ? '=' : 'contains';
  if (id === 'ip') {
    const ip = literal(checked.IP);
    replacements.IpFilter = checked.Direction === 'Source' ? `src.ip.address = ${ip}` : checked.Direction === 'Destination' ? `dst.ip.address = ${ip}` : `(src.ip.address = ${ip} OR dst.ip.address = ${ip})`;
  }
  let fields = [...q.Fields];
  if (id === 'hash') {
    const algorithm = {32: 'md5', 40: 'sha1', 64: 'sha256'}[checked.Hash.length];
    const hashFields = [`src.process.image.${algorithm}`, `tgt.process.image.${algorithm}`, `tgt.file.${algorithm}`];
    replacements.HashFilter = `(${hashFields.map(f => `${f} = ${literal(checked.Hash)}`).join(' OR ')})`;
    fields = fields.filter(f => !f.endsWith('.sha256')).concat(hashFields);
  }
  let filter = q.Filter.replace(/\{\{([A-Za-z][A-Za-z0-9]*)\}\}/g, (_, key) => {
    if (!Object.hasOwn(replacements, key)) throw Error(`Unknown catalog placeholder: ${key}`);
    return replacements[key];
  });
  const notices = [], chosen = [];
  if (scope !== 'none') {
    if (devices.length > 20000) throw Error('Device filter is too long.');
    const lines = [...new Set(devices.replace(/\r\n/g, '\n').split('\n').map(s => s.trim()).filter(Boolean))];
    if (!lines.length || lines.length > 20) throw Error('Enter 1–20 devices, one per line.');
    for (const line of lines) {
      literal(line);
      if (line.length > 256 || (scope === 'uuids' && !/^[a-z0-9._:-]+$/i.test(line))) throw Error('Invalid device name/UUID (maximum 256 characters).');
    }
    chosen.push(...lines);
    const field = scope === 'uuids' ? 'agent.uuid' : 'endpoint.name';
    filter = `(${filter}) AND (${lines.map(s => `${field} = ${literal(s)}`).join(' OR ')})`;
    notices.push(scope === 'names' ? 'Endpoint names can be duplicated. UUIDs are preferable when you know them.' : 'Agent UUIDs must match the IDs recorded in your telemetry.');
  } else notices.push('No device filter is added. Select the intended accounts/devices in SentinelOne before running.');
  let window = null;
  if (id === 'incident') {
    const center = Date.parse(checked.IncidentUtc), delta = Number(checked.Minutes) * 60000;
    const start = center - delta, end = center + delta;
    if (end > now + 60000) throw Error('Incident window ends in the future; choose an earlier incident or a smaller window.');
    filter = `(${filter}) AND event.time >= ${start} AND event.time <= ${end}`;
    window = {start: new Date(start).toISOString(), end: new Date(end).toISOString()};
    notices.push(`Incident window: ${window.start} to ${window.end}. Also select a console time range covering it. The event.time filter uses EDR epoch milliseconds.`);
  }
  const query = view === 'summary'
    ? `${filter}\n| group events=count(), firstSeen=min(event.time), lastSeen=max(event.time) by ${q.SummaryBy.join(', ')}\n| sort -events`
    : filter;
  notices.push('Choose the time range and result limits in SentinelOne. Missing telemetry or no matches do not prove absence; a match is not a malicious verdict.');
  return {query, fields, notices, window, deviceCount: chosen.length};
}
