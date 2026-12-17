import {catalog, defaults, buildQuery} from './engine.mjs';
const $ = id => document.getElementById(id);
const parameterHints = {Domain: 'example.com', IP: '192.0.2.10', Hash: 'MD5, SHA-1 or SHA-256', Process: 'powershell.exe or an image path', Text: 'Literal command-line text', User: 'DOMAIN\\alice', Path: 'C:\\Temp\\', Parent: 'w3wp.exe', Child: 'powershell.exe', IncidentUtc: '2026-01-02T10:00:00Z', Minutes: 'Minutes before and after', Storyline: 'Exact recorded storyline ID', DestinationIP: 'Optional destination IPv4/IPv6', Port: 'Optional destination TCP port', FailureStatus: 'Optional exact failure status from your console', SourceIP: 'Optional login-source IPv4/IPv6', File: 'setup.exe or a full image-path fragment', WithinMinutes: 'Maximum minutes after download', Identity:'Exact recorded process UID or storyline ID', WorkerUID:'Optional root/worker process UID', RootPath:'C:\\inetpub\\wwwroot or /var/www', Extension:'aspx or .php', SourceDevice:'Exact source hostname recorded in telemetry', Indicator:'Hash, exact filename, path fragment or command text', Device:'Exact recorded agent UUID or endpoint name', ContainmentUtc:'2026-01-02T10:00:00Z'};
let snippet, inputs = new Map(), currentQuery = '';
for (const category of new Set(catalog.map(q => q.Category))) $('category').add(new Option(category, category));
function renderTemplates() {
  $('preset').replaceChildren();
  for (const q of catalog.filter(q => q.Category === $('category').value)) $('preset').add(new Option(q.Title, q.Id));
  renderParameters();
}
function renderParameters() {
  snippet = catalog.find(q => q.Id === $('preset').value);
  $('view').options[1].disabled=!!snippet.PowerQueryOnly;
  $('view').options[0].textContent=snippet.PowerQueryOnly?'PowerQuery correlation':'PowerQuery summary';
  if(snippet.PowerQueryOnly) $('view').value='summary';
  inputs = new Map(); $('parameters').replaceChildren();
  const values = defaults(snippet.Id);
  for (const p of snippet.Parameters) {
    const label = document.createElement('label'); label.htmlFor = `parameter-${p.Name}`;
    const labels={IncidentUtc:'Incident UTC timestamp',Minutes:'Minutes on each side',Storyline:'Storyline ID',DestinationIP:'Destination IP',Port:'Destination port',FailureStatus:'Exact failure status',SourceIP:'Login source IP',LogonMode:'Logon types',File:'File/path fragment',WithinMinutes:'Maximum minutes after download',IdentityType:'Identify source process by',Identity:'Recorded identity',WorkerUID:'Worker/process UID (direct relationships)',RootPath:'Web-root directory',Extension:'File extension',ModuleMode:'Module path view',SourceDevice:'Source device name',IndicatorType:'Indicator type',Indicator:'Indicator value',DeviceKind:'Match required device by',Device:'Required device',ContainmentUtc:'Containment UTC timestamp'};
    label.textContent=(labels[p.Name]||p.Name)+(p.Optional?' (optional)':'');
    const input = document.createElement(p.Kind === 'Enum' ? 'select' : 'input');
    input.id = label.htmlFor;
    if (p.Kind === 'Enum') for (const value of p.AllowedValues) input.add(new Option(value, value));
    else { input.type = ['Minutes','Port'].includes(p.Kind) ? 'number' : 'text'; input.placeholder = parameterHints[p.Name] || ''; input.autocomplete = 'off'; input.spellcheck = false; input.maxLength = 4096; if(['Minutes','Port'].includes(p.Kind)) { input.min = 1; input.max = p.Kind==='Port'?65535:1440; } }
    input.value = values[p.Name]; input.addEventListener('input', update); input.addEventListener('change', update);
    inputs.set(p.Name, input); $('parameters').append(label, input);
  }
  $('no-parameters').hidden = snippet.Parameters.length > 0;
  update();
}
function update() {
  currentQuery = ''; $('copy').disabled = true; $('status').textContent = ''; $('query').value = '';
  $('query-title').textContent = snippet.Title; $('description').textContent = snippet.Description;
  $('reference').textContent = snippet.Docs;
  $('query-kind').textContent = $('view').value === 'summary' ? (snippet.PowerQueryOnly?'POWERQUERY CORRELATION':'POWERQUERY SUMMARY') : 'S1QL 2.0 EVENTS FILTER';
  $('summary-note').hidden = $('view').value !== 'summary';
  $('summary-note').textContent=snippet.OutputNote||'Summary counts matching telemetry and shows first/last recorded event.time values. EDR examples use epoch milliseconds; no timestamp unit conversion is applied.';
  $('device-input').hidden = $('scope').value === 'none';
  $('devices').placeholder = $('scope').value === 'uuids' ? 'agent-uuid-1\nagent-uuid-2' : 'PC-01\nPC-02';
  $('error').hidden = true; $('error').textContent = '';
  let fields = snippet.Fields;
  $('notices').replaceChildren();
  try {
    const result = buildQuery({id: snippet.Id, values: Object.fromEntries([...inputs].map(([key, input]) => [key, input.value])), view: $('view').value, scope: $('scope').value, devices: $('devices').value});
    currentQuery = result.query; $('query').value = currentQuery; $('copy').disabled = false; fields = result.fields;
    for (const notice of result.notices) { const item = document.createElement('li'); item.textContent = notice; $('notices').append(item); }
  } catch(e) { $('error').textContent = e.message; $('error').hidden = false; }
  $('fields').replaceChildren();
  for (const field of fields) { const code = document.createElement('code'); code.textContent = field; $('fields').append(code); }
}
$('category').addEventListener('change', renderTemplates);
$('preset').addEventListener('change', renderParameters);
for (const id of ['view','scope']) $(id).addEventListener('change', update);
$('devices').addEventListener('input', update);
$('copy').addEventListener('click', async () => {
  if (!currentQuery) return;
  try { await navigator.clipboard.writeText(currentQuery); $('status').textContent = 'Query copied. Choose accounts, devices and time range in SentinelOne before running.'; }
  catch { $('query').focus(); $('query').select(); $('status').textContent = 'Clipboard unavailable. The query is selected for manual copying.'; }
});
$('reset').addEventListener('click', () => { $('category').selectedIndex = 0; $('view').value = 'summary'; $('scope').value = 'none'; $('devices').value = ''; renderTemplates(); });
renderTemplates();
