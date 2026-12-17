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
  if(p.Optional && !value.trim()) return null;
  switch (p.Kind) {
    case 'Enum': {
      const match = p.AllowedValues.find(v => v.toLowerCase() === value.toLowerCase());
      if (!match) throw Error(`Choose ${p.AllowedValues.join(', ')}.`);
      return match;
    }
    case 'RootPath': {
      literal(value);
      const slash=String.fromCharCode(92),unc=value.startsWith(slash.repeat(2))&&value.split(slash).filter(Boolean).length>=2;
      const drive=/^[a-z]:/i.test(value)&&['/',slash].includes(value[2]);
      if(!drive&&!unc&&!value.startsWith('/'))throw Error('Enter an absolute web-root directory, e.g. C:'+slash+'inetpub'+slash+'wwwroot or /var/www.');
      return value;
    }
    case 'Extension': {
      const extension=value.replace(/^\./,'');
      if(!/^[a-z0-9]{1,16}$/i.test(extension))throw Error('Enter one extension such as aspx or .php (1–16 letters/digits).');
      return extension;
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
    case 'Port':
      if(!/^\d+$/.test(value) || Number(value)<1 || Number(value)>65535) throw Error('Choose a TCP port from 1 to 65535.');
      return String(Number(value));
    case 'Minutes':
      if (!/^\d+$/.test(value) || Number(value) < 1 || Number(value) > 1440) throw Error(p.Name==='WithinMinutes'?'Choose 1–1440 minutes after download.':'Choose 1–1440 minutes on each side.');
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
  if(q.PowerQueryOnly && view!=='summary') throw Error('This correlation requires PowerQuery; an Events filter cannot express the relationship.');
  if (!['summary', 'events'].includes(view)) throw Error('Choose Summary or Events.');
  if (!['none', 'names', 'uuids'].includes(scope)) throw Error('Choose a supported device filter.');
  const checked = Object.create(null), replacements = Object.create(null);
  for (const p of q.Parameters) {
    try { checked[p.Name] = parameter(p, values[p.Name] ?? p.Default); }
    catch (e) { throw Error(`${p.Name}: ${e.message}`); }
    if(checked[p.Name]!==null) replacements[p.Name] = literal(checked[p.Name]);
  }
  if (id === 'domain') replacements.DomainMatch = checked.Match === 'Exact' ? '=' : 'contains';
  if (id === 'ip') {
    const ip = literal(checked.IP);
    replacements.IpFilter = checked.Direction === 'Source' ? `src.ip.address = ${ip}` : checked.Direction === 'Destination' ? `dst.ip.address = ${ip}` : `(src.ip.address = ${ip} OR dst.ip.address = ${ip})`;
  }
  if(id==='remote-logins') replacements.RemoteTypes=checked.LogonMode==='RDP'
    ? 'event.login.type in ("REMOTE_INTERACTIVE", "CACHED_REMOTE_INTERACTIVE")'
    : 'event.login.type in ("REMOTE_INTERACTIVE", "CACHED_REMOTE_INTERACTIVE", "NETWORK", "NETWORK_CREDENTIALS", "NETWORK_CLEAR_TEXT")';
  let fields = [...q.Fields];
  if (id === 'hash') {
    const algorithm = {32: 'md5', 40: 'sha1', 64: 'sha256'}[checked.Hash.length];
    const hashFields = [`src.process.image.${algorithm}`, `tgt.process.image.${algorithm}`, `tgt.file.${algorithm}`];
    replacements.HashFilter = `(${hashFields.map(f => `${f} = ${literal(checked.Hash)}`).join(' OR ')})`;
    fields = fields.filter(f => !f.endsWith('.sha256')).concat(hashFields);
  }
  if(checked.IdentityType){
    const field=checked.IdentityType==='Process UID'?'src.process.uid':'src.process.storyline.id';
    replacements.ActorIdentity=`${field} = ${literal(checked.Identity)}`;
  }
  if(id==='web-root-changes'){
    const slash=String.fromCharCode(92), raw=checked.RootPath;
    const windows=/^[a-z]:/i.test(raw)||raw.startsWith(slash.repeat(2));
    let prefix=windows?raw.replaceAll('/',slash):raw;
    const separator=windows?slash:'/';
    while(prefix.endsWith(separator)&&prefix.length>1)prefix=prefix.slice(0,-1);
    if(!prefix.endsWith(separator))prefix+=separator;
    const escape=value=>[...value].map(c=>(`${slash}^$.*+?()[]{}|`.includes(c)?slash:'')+c).join('');
    const operator=windows?'matches':'matches:matchcase';
    replacements.WebRootFilter='('+['tgt.file.path','tgt.file.oldPath'].map(field=>{
      let clause=`${field} ${operator} ${literal('^'+escape(prefix))}`;
      if(checked.Extension!=null)clause+=` AND ${field} ${operator} ${literal(slash+'.'+checked.Extension+'$')}`;
      return '('+clause+')';
    }).join(' OR ')+')';
  }
  if(id==='lateral-movement'){
    const constraint=(body,source,userFields)=>{
      if(checked.SourceDevice!=null)body=`(${body}) AND ${source} = ${literal(checked.SourceDevice)}`;
      if(checked.User!=null)body=`(${body}) AND (${userFields.map(field=>field+' = '+literal(checked.User)).join(' OR ')})`;
      return '('+body+')';
    };
    let network='event.type = "IP Connect" AND event.network.direction = "OUTGOING" AND dst.port.number in (22, 135, 445, 3389, 5985, 5986)';
    if(checked.DestinationIP!=null)network+=` AND dst.ip.address = ${literal(checked.DestinationIP)}`;
    const branches=[constraint(network,'endpoint.name',['src.process.user'])];
    if(checked.DestinationIP==null){
      branches.push(constraint('event.category = "logins" AND event.login.type in ("REMOTE_INTERACTIVE", "CACHED_REMOTE_INTERACTIVE", "NETWORK", "NETWORK_CREDENTIALS", "NETWORK_CLEAR_TEXT")','src.endpoint.name',['event.login.userName','event.login.tgt.user.name']));
      branches.push(constraint('event.type = "Process Creation" AND (tgt.process.name in:anycase ("psexec.exe", "psexec64.exe", "paexec.exe", "wmic.exe", "winrs.exe", "ssh.exe", "ssh") OR (tgt.process.name in:anycase ("powershell.exe", "pwsh.exe") AND tgt.process.cmdline contains ("Invoke-Command", "Enter-PSSession", "New-PSSession")))','endpoint.name',['src.process.user','tgt.process.user']));
    }
    replacements.LateralFilter='('+branches.join(' OR ')+')';
  }
  if(id==='payload-prevalence'){
    const value=checked.Indicator;
    const mappings={Filename:['src.process.name','tgt.process.name','tgt.file.name'],Path:['src.process.image.path','tgt.process.image.path','tgt.file.path'], 'Command text':['src.process.cmdline','tgt.process.cmdline']};
    if(checked.IndicatorType==='Hash'){
      const hash=parameter({Kind:'Hash'},value),algorithm={32:'md5',40:'sha1',64:'sha256'}[hash.length];
      const hashes=[`src.process.image.${algorithm}`,`tgt.process.image.${algorithm}`,`tgt.file.${algorithm}`];
      if(algorithm!=='sha256')hashes.push(`module.${algorithm}`);
      replacements.IndicatorFilter='('+hashes.map(field=>field+' = '+literal(hash)).join(' OR ')+')';
      fields.push(...hashes);
    }else{
      const operator=checked.IndicatorType==='Filename'?'=':'contains';
      replacements.IndicatorFilter='('+mappings[checked.IndicatorType].map(field=>field+' '+operator+' '+literal(value)).join(' OR ')+')';
    }
  }
  if(id==='post-containment'){
    if(Date.parse(checked.ContainmentUtc)>now)throw Error('Containment timestamp must not be in the future.');
    if(checked.Device.length>256 || (checked.DeviceKind==='Agent UUID'&&!/^[a-z0-9._:-]+$/i.test(checked.Device)))throw Error('Enter a recorded device name/UUID, up to 256 characters.');
    replacements.RequiredDevice=`${checked.DeviceKind==='Agent UUID'?'agent.uuid':'endpoint.name'} = ${literal(checked.Device)}`;
    replacements.ContainmentMs=String(Date.parse(checked.ContainmentUtc));
  }
  let filter = q.Filter.replace(/\{\{([A-Za-z][A-Za-z0-9]*)\}\}/g, (_, key) => {
    if (!Object.hasOwn(replacements, key)) throw Error(`Unknown catalog placeholder: ${key}`);
    return replacements[key];
  });
  const addOptional=(name,fields,operator='contains')=>{
    if(checked[name]!=null) filter=`(${filter}) AND (${fields.map(field=>`${field} ${operator} ${literal(checked[name])}`).join(' OR ')})`;
  };
  if(id==='iis-lineage')addOptional('WorkerUID',['src.process.uid','src.process.parent.uid','tgt.process.uid'],'=');
  if(id==='process-files')addOptional('Path',['tgt.file.path']);
  if(id==='process-modules'){
    addOptional('Path',['module.path']);
    if(checked.ModuleMode==='Common user/temp paths')filter=`(${filter}) AND module.path contains (${['\\Temp\\','\\AppData\\','\\Downloads\\','\\Users\\Public\\','/tmp/','/var/tmp/'].map(literal).join(', ')})`;
  }
  if(id==='persistence-investigation'){
    addOptional('User',['src.process.user','tgt.process.user'],'=');
    addOptional('Storyline',['src.process.storyline.id','tgt.process.storyline.id'],'=');
    addOptional('Path',['registry.keyPath','registry.value','tgt.file.path','tgt.process.cmdline','task.name']);
  }
  if(id==='credential-access'){
    addOptional('Process',['src.process.name','tgt.process.name']);
    addOptional('User',['src.process.user','tgt.process.user'],'=');
  }
  if(id==='dns-failures') addOptional('Domain',['event.dns.request']);
  if(['dns-failures','connection-failures','security-tampering'].includes(id)) addOptional('Process',['src.process.name','tgt.process.name']);
  if(id==='connection-failures'){
    addOptional('DestinationIP',['dst.ip.address'],'=');
    if(checked.Port!=null) filter=`(${filter}) AND dst.port.number = ${checked.Port}`;
    if(checked.FailureStatus!=null){if(checked.FailureStatus.toUpperCase()==='SUCCESS') throw Error('FailureStatus must not be SUCCESS.');addOptional('FailureStatus',['event.network.connectionStatus'],'=');}
  }
  if(id==='remote-logins'){
    addOptional('User',['event.login.userName','event.login.tgt.user.name'],'=');
    addOptional('SourceIP',['src.endpoint.ip.address'],'=');
  }
  if(['service-installation','security-tampering'].includes(id)) addOptional('User',['src.process.user','tgt.process.user'],'=');
  const notices = [], chosen = [];
  if(id==='connection-failures' && checked.FailureStatus==null) notices.push('No exact failure status selected: non-success may include unknown/pending values. Review the recorded status; no firewall/root-cause inference is made.');
  if(id==='lateral-movement')notices.push(checked.DestinationIP!=null?'Destination IP selected: only outgoing connection candidates are returned; login/tool events are deliberately excluded because their destination IP is not assumed.':'Review connection status, login outcome and tool arguments. Common ports/remote administration are not proof of lateral movement.');
  if(id==='payload-prevalence')notices.push('Prevalence is limited to the devices/accounts/time you select. Clear device filters deliberately for a wider search; matchingDevices counts grouped agent identities, not guaranteed physical machines.');
  if(id==='post-containment')notices.push('Recorded event-time pivot: '+checked.ContainmentUtc+'. Choose a console time range covering containment to now. Delayed ingestion, endpoint clock errors and expected local activity mean this is not a containment-failure verdict. Existing device filters intersect with the required device.');
  let deviceCondition='';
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
    deviceCondition=`(${lines.map(s => `${field} = ${literal(s)}`).join(' OR ')})`;
    filter = `(${filter}) AND ${deviceCondition}`;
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
  let query = view === 'summary'
    ? (q.SummaryPipeline?`${filter}\n${q.SummaryPipeline}`:`${filter}\n| group events=count(), firstSeen=min(event.time), lastSeen=max(event.time) by ${q.SummaryBy.join(', ')}\n| sort -events`)
    : filter;
  if(id==='download-execution'){
    let executionFilter=`event.type = "Process Creation" AND agent.uuid = * AND agent.uuid != "" AND tgt.process.image.path = * AND tgt.process.image.path != "" AND event.time = * AND tgt.process.image.path contains ${literal(checked.File)}`;
    if(deviceCondition) executionFilter=`(${executionFilter}) AND ${deviceCondition}`;
    query=`| sql inner join downloaded=(
  ${filter}
  | columns device=agent.uuid, path=tgt.file.path, downloadedAt=event.time, originUrl=tgt.file.origin.locationPath, downloader=src.process.name, downloadEvent=event.id
), executed=(
  ${executionFilter}
  | columns device=agent.uuid, path=tgt.process.image.path, executedAt=event.time, endpoint=endpoint.name, process=tgt.process.name, commandLine=tgt.process.cmdline, executionEvent=event.id
) on device, path
| filter executedAt > downloadedAt AND executedAt - downloadedAt <= ${Number(checked.WithinMinutes)*60000}
| columns endpoint, device, path, originUrl, downloader, process, commandLine, downloadedAt, executedAt, downloadEvent, executionEvent
| sort -executedAt`;
    notices.push('Correlation can be expensive: use a narrow console time range and a specific file/path. All matching pairs are retained; multiple downloads or launches can multiply rows.');
    notices.push('Both join inputs include device filters set on this page. In CLI option 6, its added initial UUID filter does not automatically constrain independent join inputs: set device UUIDs here too.');
  }
  notices.push('Choose the time range and result limits in SentinelOne. Missing telemetry or no matches do not prove absence; a match is not a malicious verdict.');
  return {query, fields, notices, window, deviceCount: chosen.length};
}
