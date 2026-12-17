import {test} from 'node:test';
import assert from 'node:assert/strict';
import {catalog, literal, defaults, buildQuery} from '../s1-query/engine.mjs';
const now = Date.parse('2026-06-01T12:00:00Z');
const values = {Domain:'example.com',Match:'Exact',IP:'192.0.2.10',Direction:'Both',Hash:'a'.repeat(64),Process:'powershell.exe',Text:'encodedcommand',User:'DOMAIN\\alice',Path:'C:\\Temp\\',Parent:'w3wp.exe',Child:'powershell.exe',IncidentUtc:'2026-06-01T10:00:00Z',Minutes:'15'};
const build = (id, overrides={}) => buildQuery({id,values,now,...overrides});
test('17 unique presets retain purpose, telemetry fields and references in two categories',()=>{
 assert.equal(catalog.length,17);assert.equal(new Set(catalog.map(q=>q.Id)).size,17);
 assert.equal(catalog.filter(q=>q.Category==='Everyday summaries').length,8);
 assert.equal(catalog.filter(q=>q.Category==='Investigation templates').length,9);
 for(const q of catalog){assert.ok(q.Description&&q.Docs&&q.Fields.length&&q.SummaryBy.length);if(q.Category==='Everyday summaries')assert.equal(q.Parameters.length,0);}
});
for(const q of catalog) test(`${q.Id}: summary/events retain filter semantics, scoped groups and readable limits`,()=>{
 const events=build(q.Id,{view:'events'}), summary=build(q.Id);
 assert.equal(summary.query.split('\n')[0],events.query);
 assert.ok(summary.query.includes(`| group events=count(), firstSeen=min(event.time), lastSeen=max(event.time) by ${q.SummaryBy.join(', ')}`));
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
