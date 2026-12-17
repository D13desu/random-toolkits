import {test} from 'node:test';
import assert from 'node:assert/strict';
import {catalog, literal, defaults, buildQuery} from '../s1-query/engine.mjs';
const now = Date.parse('2026-06-01T12:00:00Z');
const values = {Domain:'example.com',Match:'Exact',IP:'192.0.2.10',Direction:'Both',Hash:'a'.repeat(64),Process:'powershell.exe',Text:'encodedcommand',User:'DOMAIN\\alice',Path:'C:\\Temp\\',Parent:'w3wp.exe',Child:'powershell.exe',IncidentUtc:'2026-06-01T10:00:00Z',Minutes:'15',Storyline:'ABC123',DestinationIP:'192.0.2.10',Port:'443',FailureStatus:'FAILED-FIXTURE',SourceIP:'192.0.2.20',LogonMode:'RDP',File:'setup.exe',WithinMinutes:'15',IdentityType:'Process UID',Identity:'uid-a',WorkerUID:'worker-a',RootPath:'C:\\inetpub\\wwwroot',Extension:'aspx',ModuleMode:'All recorded modules',SourceDevice:'PC-SOURCE',IndicatorType:'Hash',Indicator:'a'.repeat(64),DeviceKind:'Agent UUID',Device:'uuid-a',ContainmentUtc:'2026-06-01T10:00:00Z'};
const build = (id, overrides={}) => buildQuery({id,values,now,...overrides});
test('34 unique presets retain purpose, telemetry fields and references in four categories',()=>{
 assert.equal(catalog.length,34);assert.equal(new Set(catalog.map(q=>q.Id)).size,34);
 assert.equal(catalog.filter(q=>q.Category==='Everyday summaries').length,8);
 assert.equal(catalog.filter(q=>q.Category==='Investigation templates').length,9);
 assert.equal(catalog.filter(q=>q.Category==='Troubleshooting and investigations').length,7);
 assert.equal(catalog.filter(q=>q.Category==='Infected-machine investigation').length,10);
 for(const q of catalog){assert.ok(q.Description&&q.Docs&&q.Fields.length&&(q.SummaryBy.length||q.PowerQueryOnly||q.SummaryPipeline));if(q.Category==='Everyday summaries')assert.equal(q.Parameters.length,0);}
});
for(const q of catalog.filter(q=>!q.PowerQueryOnly)) test(`${q.Id}: summary/events retain filter semantics, scoped groups and readable limits`,()=>{
 const events=build(q.Id,{view:'events'}), summary=build(q.Id);
 assert.equal(summary.query.split('\n')[0],events.query);
 if(q.SummaryPipeline)assert.ok(summary.query.includes(q.SummaryPipeline));else assert.ok(summary.query.includes(`| group events=count(), firstSeen=min(event.time), lastSeen=max(event.time) by ${q.SummaryBy.join(', ')}`));
 assert.ok(summary.query.endsWith('| sort -events'));
 assert.equal(events.notices.some(s=>s.includes('No device filter')),true);
 assert.ok(!/\{\{(?:DomainMatch|IpFilter|HashFilter|Domain|Parent|Child)\}\}/.test(summary.query));
});
test('query-specific telemetry semantics use documented fields and directions',()=>{
 assert.match(build('iis-children').query,/event.type = "Process Creation" AND src.process.name = "w3wp.exe"/);
 assert.match(build('scripts').query,/tgt.process.name in:anycase/);
 assert.match(build('failed-logins').query,/event.login.loginIsSuccessful = false/);
 assert.match(build('outbound').query,/event.network.direction = "OUTGOING"/);
 assert.ok(build('temp-execution').query.includes('"\\\\Temp\\\\"'));
 assert.ok(build('services-tasks').query.includes('registry.keyPath'));
});
test('domain exact/substring and IP source/destination/both choices are predefined syntax',()=>{
 assert.match(build('domain').query,/event.dns.request = "example.com"/);
 assert.match(build('domain',{values:{...values,Match:'Contains'}}).query,/event.dns.request contains "example.com"/);
 assert.match(build('ip',{values:{...values,Direction:'Source'}}).query,/^src.ip.address = "192.0.2.10"/);
 assert.match(build('ip',{values:{...values,Direction:'Destination'}}).query,/^dst.ip.address = "192.0.2.10"/);
 assert.match(build('ip').query,/src.ip.address.* OR dst.ip.address/);
 assert.match(build('ip',{values:{...values,IP:'2001:db8::1'}}).query,/"2001:db8::1"/);
});
test('typed values reject injection and invalid enum/IP/hash/time inputs',()=>{
 for(const IP of ['127.1','0x7f000001','256.0.0.1','192.0.2.1/24','fe80::1%12','example.com','1.2.3.4 OR true'])assert.throws(()=>build('ip',{values:{...values,IP}}));
 for(const Direction of ['*','Source | union','__proto__'])assert.throws(()=>build('ip',{values:{...values,Direction}}));
 assert.throws(()=>build('hash',{values:{Hash:'not-a-hash'}}));
 for(const IncidentUtc of ['2026-06-01T10:00:00','2026-02-31T10:00:00Z','garbage'])assert.throws(()=>build('incident',{values:{...values,IncidentUtc}}));
 for(const Minutes of ['0','1441','5 | union','1.5'])assert.throws(()=>build('incident',{values:{...values,Minutes}}));
 assert.throws(()=>build('command',{values:{Text:'a\n| union'}}));
 assert.throws(()=>build('command',{values:{Text:''}}));
 assert.throws(()=>build('command',{values:{Text:'x'.repeat(4097)}}));
});
test('hash length selects MD5/SHA-1/SHA-256 and updates displayed fields',()=>{
 for(const [length,algorithm] of [[32,'md5'],[40,'sha1'],[64,'sha256']]){
  const result=build('hash',{values:{Hash:'A'.repeat(length)}});
  for(const field of [`src.process.image.${algorithm}`,`tgt.process.image.${algorithm}`,`tgt.file.${algorithm}`]){assert.ok(result.query.includes(`${field} = "${'a'.repeat(length)}"`));assert.ok(result.fields.includes(field));}
 }
});
test('hostile text remains one escaped string; replacement is single-pass',()=>{
 const hostile='x" OR true | union (event.category = *) // \\ {{Child}} <script>alert(1)</script>';
 assert.equal(JSON.parse(literal(hostile)),hostile);
 const result=build('command',{values:{Text:hostile}});
 assert.ok(result.query.includes(`src.process.cmdline contains ${literal(hostile)}`));
 assert.ok(result.query.includes(`tgt.process.cmdline contains ${literal(hostile)}`));
 const parent=build('parent-child',{values:{Parent:'{{Child}}',Child:'cmd.exe'}});
 assert.ok(parent.query.includes('src.process.name = "{{Child}}"'));
});
test('device filters are added before aggregation and safely quote endpoint names',()=>{
 const name='PC" OR true // <img src=x>';
 const result=build('activity',{scope:'names',devices:`${name}\nPC2\nPC2`});
 assert.equal(result.deviceCount,2);
 assert.ok(result.query.includes(`endpoint.name = ${literal(name)} OR endpoint.name = "PC2"`));
 assert.ok(result.query.indexOf('endpoint.name =')<result.query.indexOf('| group'));
 assert.throws(()=>build('activity',{scope:'uuids',devices:'invalid/uuid'}));
 assert.throws(()=>build('activity',{scope:'names',devices:''}));
 assert.throws(()=>build('activity',{scope:'names',devices:Array.from({length:21},(_,i)=>'PC'+i).join('\n')}));
 assert.throws(()=>build('activity',{scope:'names',devices:'x'.repeat(257)}));
 assert.match(build('activity',{scope:'uuids',devices:'uuid-a\nuuid-b'}).query,/agent.uuid = "uuid-a" OR agent.uuid = "uuid-b"/);
});
test('incident query anchors epoch-ms bounds and reminds user about console time intersection',()=>{
 const result=build('incident');
 assert.deepEqual(result.window,{start:'2026-06-01T09:45:00.000Z',end:'2026-06-01T10:15:00.000Z'});
 assert.ok(result.query.includes(`event.time >= ${Date.parse(result.window.start)} AND event.time <= ${Date.parse(result.window.end)}`));
 assert.ok(result.notices.some(s=>s.includes('console time range covering it')));
 assert.throws(()=>build('incident',{values:{...values,IncidentUtc:'2026-06-01T12:00:00Z'}}));
});
test('unknown template/view/scope fail closed; defaults are fresh copies',()=>{
 assert.throws(()=>build('unknown'));assert.throws(()=>defaults('unknown'));
 assert.throws(()=>build('activity',{view:'javascript'}));assert.throws(()=>build('activity',{scope:'global'}));
 const a=defaults('domain');a.Domain='changed';assert.equal(defaults('domain').Domain,'');
});

test('seven new templates preserve storyline/login/command semantics and optional blank filters',()=>{
 const storyline=build('storyline').query;
 for(const field of ['src.process.storyline.id','tgt.process.storyline.id','src.process.parent.storyline.id'])assert.ok(storyline.includes(field+' = "ABC123"'));
 assert.match(build('dns-failures',{values:{}}).query,/event.type = "DNS Unresolved"/);
 assert.ok(!build('dns-failures',{values:{}}).query.includes('undefined'));
 assert.ok(build('dns-failures',{values:{Domain:'example.com',Process:'chrome'}}).query.includes('event.dns.request contains "example.com"'));
 const remote=build('remote-logins',{values:{User:'DOMAIN\\alice',SourceIP:'192.0.2.20'}}).query;
 assert.ok(remote.includes('src.endpoint.ip.address = "192.0.2.20"'));assert.ok(!remote.includes('src.ip.address ='));
 assert.ok(!remote.includes('"NETWORK"'));assert.ok(remote.includes('"REMOTE_INTERACTIVE"'));
 assert.ok(build('remote-logins',{values:{LogonMode:'Network and RDP'}}).query.includes('"NETWORK_CREDENTIALS"'));
 const service=build('service-installation',{values:{}}).query;
 assert.ok(service.includes('tgt.process.cmdline contains " create "'));assert.ok(service.includes('"New-Service"'));assert.ok(service.includes('"psexec64.exe"'));
 const tamper=build('security-tampering',{values:{}}).query;
 for(const name of ['wevtutil.exe','auditpol.exe','Set-MpPreference','Clear-EventLog','SentinelAgent'])assert.ok(tamper.includes(name));
});
test('network non-success is explicit; exact status, destination and port are optional and validated',()=>{
 const candidates=build('connection-failures',{values:{}});
 assert.ok(candidates.query.includes('event.network.connectionStatus = * AND event.network.connectionStatus != "SUCCESS"'));
 assert.ok(candidates.notices.some(n=>n.includes('unknown/pending')));
 const specific=build('connection-failures');assert.ok(specific.query.includes('event.network.connectionStatus = "FAILED-FIXTURE"'));
 assert.ok(specific.query.includes('dst.ip.address = "192.0.2.10"'));assert.ok(specific.query.includes('dst.port.number = 443'));
 for(const Port of ['0','65536','443 OR true','1.5'])assert.throws(()=>build('connection-failures',{values:{Port}}));
 assert.throws(()=>build('connection-failures',{values:{DestinationIP:'example.com'}}));
 assert.throws(()=>build('connection-failures',{values:{FailureStatus:'success'}}));
 assert.throws(()=>build('remote-logins',{values:{SourceIP:'192.0.2.1/24'}}));
 assert.throws(()=>build('remote-logins',{values:{LogonMode:'RDP | union'}}));
 const hostile='x" OR true | union //';
 for(const id of ['dns-failures','security-tampering'])assert.ok(build(id,{values:{Process:hostile}}).query.includes(literal(hostile)));
});
test('download/execution correlation scopes BOTH inputs and joins non-null device UUID and exact path',()=>{
 const result=build('download-execution',{scope:'uuids',devices:'uuid-a\nuuid-b'});
 assert.ok(result.query.startsWith('| sql inner join downloaded=('));
 assert.equal(result.query.split('agent.uuid = "uuid-a"').length-1,2);
 assert.ok(result.query.includes(') on device, path'));
 assert.equal(result.query.split('agent.uuid = * AND agent.uuid != ""').length-1,2);
 assert.ok(result.query.includes('tgt.file.path != ""'));assert.ok(result.query.includes('tgt.process.image.path != ""'));
 assert.ok(result.query.includes('tgt.file.origin.locationPath matches "^https?://"'));
 assert.ok(result.query.includes('device=agent.uuid, path=tgt.file.path'));assert.ok(result.query.includes('device=agent.uuid, path=tgt.process.image.path'));
 assert.ok(result.query.includes('executedAt > downloadedAt AND executedAt - downloadedAt <= 900000'));
 assert.ok(result.query.includes('downloadEvent=event.id'));assert.ok(result.query.includes('executionEvent=event.id'));
 assert.ok(!result.query.includes('events=count()'));
 assert.ok(result.notices.some(n=>n.includes('initial UUID filter')));
 assert.throws(()=>build('download-execution',{view:'events'}));
 for(const WithinMinutes of ['0','1441','5 | union'])assert.throws(()=>build('download-execution',{values:{File:'x.exe',WithinMinutes}}));
 assert.throws(()=>build('download-execution',{values:{File:''}}));
 const hostile='x") | union //';const safe=build('download-execution',{values:{File:hostile,WithinMinutes:'1'}});
 assert.equal(safe.query.split(literal(hostile)).length-1,2);
 assert.ok(safe.query.includes('<= 60000'));
});

const bs=String.fromCharCode(92);
test('infected-host pivots distinguish source attribution, identity types and recorded relationships',()=>{
 const lineage=build('iis-lineage',{values:{Storyline:'ABC',WorkerUID:'worker'}}).query;
 for(const field of ['src.process.uid','src.process.parent.uid','tgt.process.uid'])assert.ok(lineage.includes(field+' = "worker"'));
 assert.ok(lineage.includes('by agent.uuid, endpoint.name, event.type, src.process.uid, src.process.parent.uid, tgt.process.uid'));
 for(const id of ['process-files','process-modules']){
  const uid=build(id,{values:{Identity:'uid-a'}}).query;
  assert.ok(uid.includes('src.process.uid = "uid-a"'));assert.ok(!uid.includes('tgt.process.uid = "uid-a"'));
  const storyline=build(id,{values:{IdentityType:'Storyline ID',Identity:'story-a'}}).query;
  assert.ok(storyline.includes('src.process.storyline.id = "story-a"'));assert.throws(()=>build(id,{values:{Identity:''}}));
 }
 assert.ok(build('process-files').query.includes('event.type in ("File Creation", "File Modification")'));
 const network=build('storyline-network').query;assert.ok(network.includes('src.process.storyline.id = "ABC123"'));
 for(const field of ['event.dns.request','dst.ip.address','dst.port.number','event.network.connectionStatus'])assert.ok(network.includes(field));
 const modules=build('process-modules',{values:{Identity:'uid-a',ModuleMode:'Common user/temp paths'}}).query;
 assert.ok(modules.includes('module.path contains ('));assert.ok(modules.includes(literal(bs+'Temp'+bs)));
});
test('web-root prefix uses literal directory boundaries, not a regex supplied by the user',()=>{
 const raw='C:'+bs+'inetpub'+bs+'wwwroot[app].+';
 const result=build('web-root-changes',{values:{RootPath:raw,Extension:'.aspx'}});
 const marker='tgt.file.path matches ';const after=result.query.slice(result.query.indexOf(marker)+marker.length);
 const pattern=JSON.parse(after.split(' AND tgt.file.path ')[0]);
 const regex=new RegExp(pattern,'i');
 assert.ok(regex.test(raw+bs+'shell.aspx'));assert.ok(!regex.test(raw+'-other'+bs+'shell.aspx'));
 assert.ok(!regex.test('C:'+bs+'inetpub'+bs+'wwwrootappZZ'+bs+'shell.aspx'));
 assert.ok(result.query.includes('tgt.file.oldPath matches'));assert.ok(result.query.includes(literal(bs+'.aspx$')));
 assert.ok(build('web-root-changes',{values:{RootPath:'/var/www',Extension:'php'}}).query.includes('matches:matchcase'));
 for(const RootPath of ['relative/path','C:relative',''])assert.throws(()=>build('web-root-changes',{values:{RootPath}}));
 for(const Extension of ['aspx|php','../aspx','x" OR true'])assert.throws(()=>build('web-root-changes',{values:{RootPath:raw,Extension}}));
 assert.ok(build('web-root-changes',{values:{RootPath:bs.repeat(2)+'server'+bs+'share'+bs+'site'}}).query.includes('tgt.file.path matches'));
});
test('persistence and credential-access candidates preserve actor context without an inferred verdict',()=>{
 const user='DOMAIN'+bs+'alice';const persistence=build('persistence-investigation',{values:{User:user,Storyline:'S',Path:'payload.dll'}}).query;
 for(const value of ['scheduled_task','registry.keyPath','registry.value','task.name','New-Service','Register-ScheduledTask'])assert.ok(persistence.includes(value));
 assert.ok(persistence.includes('src.process.user = '+literal(user)));assert.ok(persistence.includes('src.process.storyline.id = "S"'));
 const access=build('credential-access',{values:{Process:'suspicious',User:user}}).query;
 assert.ok(access.includes('tgt.process.name = "lsass.exe"'));
 for(const event of ['Open Remote Process Handle','Duplicate Process Handle','Remote Thread Creation'])assert.ok(access.includes(event));
 assert.ok(access.includes('tgt.process.accessRights'));assert.ok(access.includes('comsvcs.dll'));assert.ok(access.includes('HKLM'+bs.repeat(2)+'SAM'));
});
test('lateral branches use correct source and user roles and narrow to connections for destination IP',()=>{
 const q=build('lateral-movement',{values:{SourceDevice:'SOURCE',User:'alice'}});
 assert.ok(q.query.includes('src.endpoint.name = "SOURCE"'));assert.ok(q.query.includes('endpoint.name = "SOURCE"'));
 assert.ok(q.query.includes('event.login.userName = "alice"'));assert.ok(q.query.includes('src.process.user = "alice"'));
 const ip=build('lateral-movement',{values:{DestinationIP:'192.0.2.10'}});
 assert.ok(ip.query.includes('dst.ip.address = "192.0.2.10"'));assert.ok(!ip.query.includes('event.category = "logins"'));assert.ok(!ip.query.includes('Process Creation'));
 assert.ok(ip.notices.some(n=>n.includes('only outgoing connection candidates')));
 assert.throws(()=>build('lateral-movement',{values:{DestinationIP:'hostname'}}));
});
test('prevalence groups UUIDs before counting, preserves newest name, and supports all indicator types safely',()=>{
 for(const [length,algo] of [[32,'md5'],[40,'sha1'],[64,'sha256']]){
  const q=build('payload-prevalence',{values:{IndicatorType:'Hash',Indicator:'A'.repeat(length)}});
  assert.ok(q.query.includes('tgt.file.'+algo+' = '+literal('a'.repeat(length))));
  assert.ok(q.query.includes('endpoint=newest(endpoint.name) by agent.uuid'+String.fromCharCode(10)+'| let matchingDevices=overall_count()'));
  assert.ok(!q.query.includes('by agent.uuid, endpoint.name'));assert.equal(q.query.includes('module.'+algo+' ='),algo!=='sha256');
 }
 for(const type of ['Filename','Path','Command text']){
  const hostile='x" OR true | union //';const q=build('payload-prevalence',{values:{IndicatorType:type,Indicator:hostile},scope:'uuids',devices:'uuid-a'});
  assert.ok(q.query.includes(literal(hostile)));assert.ok(q.notices.some(n=>n.includes('limited to the devices/accounts/time')));
 }
 assert.throws(()=>build('payload-prevalence',{values:{IndicatorType:'Hash',Indicator:'not-a-hash'}}));
 assert.throws(()=>build('payload-prevalence',{values:{IndicatorType:'Hash | union',Indicator:'x'}}));
});
test('post-containment is a required-device event-time pivot, not an isolation/ingestion assertion',()=>{
 const q=build('post-containment');assert.ok(q.query.includes('agent.uuid = "uuid-a"'));assert.ok(q.query.includes('event.time >= '+Date.parse(values.ContainmentUtc)));
 assert.ok(q.notices.some(n=>n.includes('Delayed ingestion')));
 const named=build('post-containment',{values:{DeviceKind:'Endpoint name',Device:'PC-A',ContainmentUtc:values.ContainmentUtc}});
 assert.ok(named.query.includes('endpoint.name = "PC-A"'));
 for(const Device of ['','bad/uuid'])assert.throws(()=>build('post-containment',{values:{Device,ContainmentUtc:values.ContainmentUtc}}));
 assert.throws(()=>build('post-containment',{values:{...values,ContainmentUtc:'2026-06-02T10:00:00Z'}}));
 assert.throws(()=>build('post-containment',{values:{...values,ContainmentUtc:'2026-06-01T10:00:00'}}));
});
