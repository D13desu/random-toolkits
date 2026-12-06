import {matchRanges} from '../viewer/highlight.mjs';
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {readEVTXHeader,parseEVTXChunk,fileTime,crc32,escapeXML} from '../viewer/evtx.mjs';
import {csvRows,detectDelimiter,decodeText,logLines,logLevel,csvCell} from '../viewer/text-readers.mjs';
import {EvidenceStore,MAX_RECORDS} from '../viewer/data.mjs';
const fixture=async name=>new Uint8Array(await readFile(new URL('./fixtures/evtx/'+name+'.evtx',import.meta.url)));
const decode=bytes=>{const rows=[],issues=[];for(let i=4096;i<bytes.length;i+=65536)parseEVTXChunk(bytes.subarray(i,i+65536),{onRecord:r=>rows.push(r),onError:e=>issues.push(e)});return {rows,issues};};
test('Independent reader decodes template-based Security/System/Sysmon and inline forwarded events',async()=>{
 for(const [name,count,id,provider,time] of [
  ['security',7,'5152','Microsoft-Windows-Security-Auditing','2016-06-29T15:24:34.3460000Z'],
  ['system',108,'6009','EventLog','2017-07-12T17:16:28.2141616Z'],
  ['sysmon',41,'1','Microsoft-Windows-Sysmon','2017-12-26T13:10:29.1368792Z'],
  ['forwarded',10,'4625','Microsoft-Windows-Security-Auditing','2019-11-08T23:20:54.670500400Z']]){
  const data=await fixture(name);assert.equal(readEVTXHeader(data).checksumOK,true);
  const {rows,issues}=decode(data);assert.deepEqual(issues,[]);assert.equal(rows.length,count);assert.equal(rows[0].eventId,id);assert.equal(rows[0].provider,provider);assert.equal(rows[0].time,time);assert.match(rows[0].xml,/^<Event xmlns=/);assert.match(rows[0].xml,/<System>/);
 }
 const {rows}=decode(await fixture('security'));
 assert.equal(rows[0].computer,'temporal');assert.equal(rows[0].eventRecordId,'319457771');assert.match(rows[0].xml,/<Data Name="DestPort">3389<\/Data>/);assert.match(rows[0].xml,/0x8010000000000000/);assert.match(rows[0].xml,/<Security\/>/);
});
test('FILETIME and 64-bit substitutions remain exact without numeric rounding',async()=>{
 assert.equal(fileTime(116444736000000000n),'1970-01-01T00:00:00.0000000Z');
 assert.equal(fileTime(116444735999999999n),'1969-12-31T23:59:59.9999999Z');
 const data=await fixture('security'),chunk=data.subarray(4096),v=new DataView(chunk.buffer,chunk.byteOffset,chunk.length);
 const template=v.getUint32(512+24+4+6,true),values=template+24+v.getUint32(template+20,true),count=v.getUint32(values,true);
 let offset=values+4+count*4,changed=false;
 for(let i=0;i<count;i++){const size=v.getUint16(values+4+i*4,true),type=v.getUint8(values+6+i*4);if(type===10&&size===8&&!changed){v.setBigUint64(offset,18446744073709551615n,true);changed=true;}offset+=size;}
 assert.equal(changed,true);const {rows,issues}=decode(data);assert.match(rows[0].xml,/18446744073709551615/);assert.ok(issues.some(s=>s.includes('checksum')));
});
test('Invalid headers, chunk framing, checksum damage and truncation are explicit',async()=>{
 assert.throws(()=>readEVTXHeader(new Uint8Array(4096)),/header/);
 const original=await fixture('security');assert.throws(()=>readEVTXHeader(original.subarray(0,200)),/header/);
 const b=original.slice();b[38]=4;assert.throws(()=>readEVTXHeader(b),/3.1/);
 const chunk=original.slice(4096);chunk[0]=0;assert.throws(()=>parseEVTXChunk(chunk),/chunk header/);
 const bad=original.slice(4096);new DataView(bad.buffer).setUint32(516,0xffffffff,true);assert.throws(()=>parseEVTXChunk(bad),/record size/);
 const issues=[];assert.throws(()=>parseEVTXChunk(original.subarray(4096,5000),{onError:e=>issues.push(e)}),/truncated/);assert.ok(issues.some(s=>s.includes('Truncated')));
 assert.equal(crc32(new TextEncoder().encode('123456789')),0xcbf43926);
 assert.equal(escapeXML('<&"\''),'&lt;&amp;&quot;&apos;');assert.throws(()=>escapeXML('\0'),/invalid/);
});
test('Bounded deterministic mutations never escape as silent successful records',async()=>{
 const original=(await fixture('security')).subarray(4096);const started=performance.now();
 for(let i=0;i<80;i++){const chunk=original.slice();const offset=512+(i*773)%2200;chunk[offset]^=255;try{parseEVTXChunk(chunk,{onRecord:r=>{assert.equal(typeof r.xml,'string');assert.ok(r.xml.length<=1024*1024);},onError:e=>assert.equal(typeof e,'string')});}catch(e){assert.ok(e instanceof Error);}}
 assert.ok(performance.now()-started<5000);
});
test('CSV preserves quoted multiline fields, duplicate headers, delimiters and whitespace',()=>{
 const input='User,User,Note\r\n"Alice, Inc.","a""b","one\r\ntwo"\r\n,,\r\n';
 assert.deepEqual([...csvRows(input)],[['User','User','Note'],['Alice, Inc.','a"b','one\r\ntwo'],['','','']]);
 assert.equal(detectDelimiter('a;b;"c,d"\n1;2;3'),';');assert.equal(detectDelimiter('a\tb\tc'), '\t');
 assert.deepEqual([...csvRows('a;b\r1;2',';')],[['a','b'],['1','2']]);
 assert.throws(()=>[...csvRows('a,"unfinished')],/Unclosed/);assert.throws(()=>[...csvRows('a,"x"bad')],/Unexpected/);
 assert.equal(csvCell('=1+1'),'"\'=1+1"');assert.equal(csvCell('hello,"x"'),'"hello,""x"""');
});
test('Text readers validate UTF-8/UTF-16 and retain original log values',()=>{
 assert.equal(decodeText(new Uint8Array([255,254,97,0])), 'a');assert.equal(decodeText(new Uint8Array([239,187,191,239,187,191,97])), '\ufeffa');assert.equal(decodeText(new Uint8Array([254,255,0,97])), 'a');
 assert.throws(()=>decodeText(new Uint8Array([255])),/UTF/);assert.throws(()=>decodeText(new Uint8Array([0])),/binary/);
 assert.deepEqual([...logLines('one\r\ntwo\n')],[{line:1,text:'one'},{line:2,text:'two'}]);
 assert.equal(logLevel('2026 ERROR failed'), 'Error');assert.equal(logLevel('no severity'), '');
});
test('Filtering, timeline ordering, paging and exports follow loaded evidence',async()=>{
 const store=new EvidenceStore('evtx');for(const r of decode(await fixture('security')).rows)store.add({...r,file:'Security.evtx',source:'0',level:r.level==='0'?'LogAlways':r.level});
 assert.equal(store.page({eventId:'5152'}).total,2);assert.equal(store.page({provider:'security-auditing'}).total,7);assert.equal(store.page({search:'169.46.6.101'}).total,3);
 const newest=store.query({order:'newest'});assert.equal(newest[0].eventId,'4673');assert.equal(store.page({from:'2020-01-01T00:00:00Z'}).total,0);
 const blob=store.export({eventId:'5152'},'json');assert.equal(JSON.parse(await blob.text()).length,2);
 const csv=new EvidenceStore('csv');csv.columns=['User','User'];csv.add({values:['=1+1','b'],file:'test.csv',source:'0'});
 assert.deepEqual(JSON.parse(await csv.export({},'json').text()).columns,['User','User']);assert.match(await csv.export({},'csv').text(),/'=1\+1/);
 const log=new EvidenceStore('logs');for(let i=0;i<MAX_RECORDS+1;i++)if(!log.add({text:'x',file:'x.log',source:'0',line:i+1}))break;
 assert.equal(log.records.length,MAX_RECORDS);assert.equal(log.partial,true);assert.equal(log.page({},100000).rows.length,100);assert.equal(log.page({},0).pages,500);
});


test('Literal BinXML, CDATA and XML escaping are decoded without templates',()=>{
 const bytes=[];const u8=n=>bytes.push(n),u16=n=>bytes.push(n&255,n>>>8&255),u32=n=>{for(let i=0;i<4;i++)bytes.push(n>>>(8*i)&255);};
 const text=s=>{for(const n of Buffer.from(s,'utf16le'))bytes.push(n);};
 const element=(name,body)=>{u8(1);const sizeAt=bytes.length;u32(0);const dataAt=bytes.length;u32(512+24+bytes.length+4);u32(0);u16(0);u16(name.length);text(name);u16(0);u8(2);body();u8(4);const size=bytes.length-dataAt;for(let i=0;i<4;i++)bytes[sizeAt+i]=size>>>(8*i)&255;};
 const literal=s=>{u8(5);u8(1);u16(s.length);text(s);};
 bytes.push(15,1,1,0);
 element('Event',()=>{element('System',()=>element('EventID',()=>literal('1000')));element('EventData',()=>element('Data',()=>{const value='<script>&hello';u8(7);u16(value.length);text(value);}));});u8(0);
 const chunk=new Uint8Array(65536),v=new DataView(chunk.buffer),size=28+bytes.length;
 chunk.set(new TextEncoder().encode('ElfChnk\0'));for(const at of [8,16,24,32])v.setBigUint64(at,1n,true);v.setUint32(40,128,true);v.setUint32(44,512,true);v.setUint32(48,512+size,true);
 v.setUint32(512,0x2a2a,true);v.setUint32(516,size,true);v.setBigUint64(520,1n,true);v.setBigUint64(528,116444736000000000n,true);chunk.set(bytes,536);v.setUint32(512+size-4,size,true);v.setUint32(52,crc32(chunk.subarray(512,512+size)),true);
 const header=new Uint8Array(504);header.set(chunk.subarray(0,120));header.set(chunk.subarray(128,512),120);v.setUint32(124,crc32(header),true);
 const rows=[],issues=[];parseEVTXChunk(chunk,{onRecord:r=>rows.push(r),onError:e=>issues.push(e)});assert.deepEqual(issues,[]);assert.equal(rows.length,1);assert.match(rows[0].xml,/&lt;script&gt;&amp;hello/);
});


test('Search highlighting finds literal case-insensitive matches without altering Unicode offsets',()=>{
 assert.deepEqual(matchRanges('One two ONE','one'),[{start:0,end:3},{start:8,end:11}]);
 assert.deepEqual(matchRanges('a.b aXb','a.b'),[{start:0,end:3}]);
 assert.deepEqual(matchRanges('😀İ test İ','i'),[{start:2,end:3},{start:9,end:10}]);
 assert.deepEqual(matchRanges('<img> & x','<img>'),[{start:0,end:5}]);
 assert.deepEqual(matchRanges('abc',''),[]);
 assert.equal(matchRanges('a '.repeat(10000),'a',20).length,20);
});
