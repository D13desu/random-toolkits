import {test} from 'node:test';import assert from 'node:assert/strict';import {createHash} from 'node:crypto';
import {parseEML,decodeWords,parseParameterized,parseAddresses,mailDate,htmlEvidence,MAX_EML_BYTES} from '../eml/parser.mjs';
import {message,messageBytes,attachment,embedded} from './fixtures/eml-message.mjs';
const bytes=s=>new TextEncoder().encode(s),digest=b=>createHash('sha256').update(b).digest('hex');
test('MIME structure, exact evidence hashes, encoded identities and international filenames',async()=>{
 const {report:r,payloads}=await parseEML(messageBytes,{name:'case.eml'});
 assert.equal(r.subject,'Quarterly – report');assert.equal(r.from[0].name,'Doe, Jane');assert.equal(r.from[0].address,'jane@example.org');assert.equal(r.to[0].address,'bob@example.net');assert.equal(r.dateUTC,'2026-12-06T11:00:00.000Z');assert.equal(r.sha256,digest(messageBytes));assert.equal(r.size,messageBytes.length);
 assert.equal(r.parts.length,7);assert.equal(r.attachments.length,3);assert.equal(r.bodies.length,2);assert.equal(r.headers.filter(h=>h.name==='X-Note').length,2);
 const a=r.attachments.find(a=>a.filename==='文件.bin');assert.ok(a);assert.deepEqual(payloads.get(a.id),attachment);assert.equal(a.size,attachment.length);assert.equal(a.sha256,digest(attachment));
 const nested=r.attachments.find(a=>a.type==='message/rfc822');assert.equal(new TextDecoder().decode(payloads.get(nested.id)),embedded);assert.match(r.bodies.find(b=>b.type==='text/plain').text,/Decoded check: ✓/);assert.equal(r.issueCount,0);
});
test('Routing chronology and authentication remain recorded claims, not validation',async()=>{
 const {report:r}=await parseEML(messageBytes);assert.equal(r.hops.length,2);assert.equal(r.hops[0].from,'sender.example.org');assert.equal(r.hops[0].utc,'2026-12-06T11:00:00.000Z');assert.equal(r.hops[1].delaySeconds,2);assert.deepEqual(r.hops[0].ips,['198.51.100.10']);
 const methods=r.authentication.reports[0].methods;assert.deepEqual(methods.map(m=>[m.method,m.result]),[['spf','fail'],['dkim','pass'],['dmarc','fail']]);assert.equal(r.authentication.reports[0].server,'mx.example.net');assert.equal(r.authentication.signatures[0].selector,'mail');assert.equal(Object.hasOwn(r.authentication,'verified'),false);assert.ok(r.cues.some(c=>c.includes('Reply-To')));
});
test('HTML is reduced to passive text/references with display-host differences and no rendering',async()=>{
 const {report:r}=await parseEML(messageBytes);const html=r.bodies.find(b=>b.type==='text/html');assert.match(html.text,/Hello Bob/);assert.doesNotMatch(html.text,/__emlExecuted/);assert.match(html.html,/<script>/);
 const l=r.links.find(l=>l.source==='a[href]');assert.equal(l.url,'https://destination.example.invalid/signin?a=1&b=2');assert.equal(l.host,'destination.example.invalid');assert.ok(l.notes.includes('Displayed URL host differs from destination'));assert.ok(r.cues.some(c=>c.includes('remote image')));assert.ok(r.links.some(l=>l.source==='header List-Unsubscribe'));
 const result=htmlEvidence('<p>&lt;test&gt;&#x1f600;</p><img src="https://image.example/x"><style>evil</style><a href="javascript:alert(1)">Go</a>');assert.match(result.text,/<test>😀/);assert.equal(result.remoteImages,1);assert.equal(result.links[1].url,'javascript:alert(1)');
});
test('Header encoded words, quoted addresses and RFC 2231 continuations preserve Unicode',async()=>{
 assert.equal(decodeWords('=?UTF-8?Q?One?= =?UTF-8?Q?_two?='),'One two');assert.equal(decodeWords('literal?=  =?UTF-8?Q?word?='),'literal?=  word');assert.equal(decodeWords('=?iso-8859-1?Q?caf=E9?='),'café');
 assert.equal(parseAddresses('=?UTF-8?B?RG9lLCBKYW5l?= <jane@example.org>')[0].name,'Doe, Jane');assert.equal(parseAddresses('"A, B" <a@example.org>, b@example.org').length,2);assert.equal(parseAddresses('undisclosed-recipients:;').length,0);
 assert.equal(parseParameterized("attachment; filename*=utf-8''caf%C3%A9.txt").params.filename,'café.txt');assert.equal(parseParameterized("attachment; filename*0*=utf-8''%E6%96%87; filename*1*=%E4%BB%B6.txt").params.filename,'文件.txt');
 const {report:r}=await parseEML(bytes('From: Jörg <jörg@exämple.test>\r\nSubject: Unicode\r\n\r\nhello'));assert.equal(r.from[0].name,'Jörg');assert.equal(r.from[0].domain,'xn--exmple-cua.test');
});
test('Dates never assume the client timezone and invalid calendars remain unconverted',()=>{
 assert.equal(mailDate('Sun, 6 Dec 2026 12:00:00 +0100'),'2026-12-06T11:00:00.000Z');assert.equal(mailDate('6 Dec 2026 12:00 EST'),'2026-12-06T17:00:00.000Z');assert.equal(mailDate('6 Dec 2026 12:00'),null);assert.equal(mailDate('31 Feb 2026 12:00 +0000'),null);assert.equal(mailDate('6 Dec 2026 12:00 +2599'),null);
});
test('Malformed transfers, boundaries, charsets and duplicate fields are explicit',async()=>{
 const bad=await parseEML(bytes('From: a@example.org\r\nFrom: b@example.org\r\nContent-Type: application/octet-stream\r\nContent-Transfer-Encoding: base64\r\n\r\n!!!'));assert.equal(bad.report.attachments[0].decoded,false);assert.equal(bad.report.attachments[0].sha256,null);assert.equal(bad.payloads.size,0);assert.ok(bad.report.issues.some(s=>s.includes('Invalid base64')));assert.ok(bad.report.issues.some(s=>s.includes('Multiple from')));
 const truncated=await parseEML(bytes(message.replace('--outer--','--outer-not-closing')));assert.ok(truncated.report.issues.some(s=>s.includes('closing boundary')));
 const charset=await parseEML(bytes('From: a@example.org\r\nContent-Type: text/plain; charset=not-a-charset\r\n\r\nx'));assert.ok(charset.report.issues.some(s=>s.includes('Unsupported charset')));
 await assert.rejects(()=>parseEML(new Uint8Array(MAX_EML_BYTES+1)),/25 MiB/);await assert.rejects(()=>parseEML(new Uint8Array([0xd0,0xcf])),/\.msg/);await assert.rejects(()=>parseEML(bytes('not an email')),/headers/);
});
test('Nesting and hostile markup have bounded work',async()=>{
 let source='Content-Type: text/plain\r\n\r\nx';for(let i=0;i<24;i++)source='Content-Type: multipart/mixed; boundary=b'+i+'\r\n\r\n--b'+i+'\r\n'+source+'\r\n--b'+i+'--\r\n';const nested=await parseEML(bytes('From: a@example.org\r\n'+source));assert.ok(nested.report.issues.some(s=>s.includes('20 levels')));
 const start=performance.now(),evidence=htmlEvidence('<a href="https://example.org">'.repeat(10000)+'end');assert.ok(evidence.links.length<=1000);assert.equal(evidence.limited,true);assert.ok(performance.now()-start<5000);
});
