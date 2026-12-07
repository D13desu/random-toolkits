import {receivedIPs,enrichInvestigation} from './investigation.mjs';
// Independent, passive RFC 5322/MIME reader. No HTML execution or network lookups.
export const MAX_EML_BYTES=25*1024*1024;
const MAX_HEADERS=256*1024,MAX_PARTS=200,MAX_DEPTH=20,MAX_BODY=2*1024*1024;
const bytesOf=s=>Uint8Array.from(s,c=>c.charCodeAt(0));
function binary(bytes){let text='';for(let i=0;i<bytes.length;i+=16384)text+=String.fromCharCode(...bytes.subarray(i,i+16384));return text;}
const hex=bytes=>Array.from(bytes,b=>b.toString(16).padStart(2,'0')).join('');
async function sha256(bytes){return hex(new Uint8Array(await crypto.subtle.digest('SHA-256',bytes)));}
export function splitOutside(text,delimiter){
 const result=[];let start=0,quote=false,escape=false,comments=0,angle=0;
 for(let i=0;i<text.length;i++){const c=text[i];if(escape){escape=false;continue;}if(c==='\\'){escape=true;continue;}if(!comments&&c==='"'){quote=!quote;continue;}if(!quote){if(c==='('){if(++comments>20)throw new Error('Header comments exceed 20 nesting levels.');}else if(c===')'&&comments)comments--;else if(!comments){if(c==='<')angle++;else if(c==='>')angle=Math.max(0,angle-1);else if(c===delimiter&&!angle){result.push(text.slice(start,i));start=i+1;}}}}
 result.push(text.slice(start));return result;
}
function withoutComments(text){let out='',depth=0,quote=false,escape=false;for(const c of text){if(escape){if(!depth)out+=c;escape=false;continue;}if(c==='\\'){if(!depth)out+=c;escape=true;continue;}if(!depth&&c==='"')quote=!quote;if(!quote&&c==='('){if(++depth>20)throw new Error('Header comments exceed 20 levels.');continue;}if(!quote&&depth&&c===')'){depth--;if(!depth)out+=' ';continue;}if(!depth)out+=c;}return out;}
function textDecode(bytes,charset,issue){
 const label=(charset||'utf-8').trim();
 try{return new TextDecoder(label,{fatal:true}).decode(bytes);}catch(e){try{const decoder=new TextDecoder(label);issue('Invalid '+label+' text; replacement characters are shown.');return decoder.decode(bytes);}catch{issue('Unsupported charset '+label+'.');return '[Cannot decode charset '+label+']';}}
}
function rawText(s,issue){const bytes=bytesOf(s);try{return new TextDecoder('utf-8',{fatal:true}).decode(bytes);}catch{issue('Unencoded bytes are not valid UTF-8; a Windows-1252 display fallback is used.');return textDecode(bytes,'windows-1252',issue);}}
function qp(s,word=false){
 if(word)s=s.replace(/_/g,' ');let out='',valid=true;
 for(let i=0;i<s.length;i++){if(s[i]!=='='){out+=s[i];continue;}if(!word&&s.slice(i+1,i+3)==='\r\n'){i+=2;continue;}if(!word&&s[i+1]==='\n'){i++;continue;}const code=s.slice(i+1,i+3);if(/^[a-f\d]{2}$/i.test(code)){out+=String.fromCharCode(parseInt(code,16));i+=2;}else{out+='=';valid=false;}}
 return {bytes:bytesOf(out),valid};
}
function transfer(s,encoding,issue){
 encoding=(encoding||'7bit').trim().toLowerCase();
 if(['7bit','8bit','binary',''].includes(encoding)){if(encoding==='7bit'&&/[^\x00-\x7f]/.test(s))issue('Non-ASCII data is labelled 7bit.');return {bytes:bytesOf(s),valid:true};}
 if(encoding==='quoted-printable'){const result=qp(s);if(!result.valid)issue('Malformed quoted-printable escapes; decoded content may be incomplete.');return result;}
 if(encoding==='base64'){
  let clean=s.replace(/[\t\r\n ]/g,'');
  if(!/^[a-z\d+/]*={0,2}$/i.test(clean)||clean.length%4===1){issue('Invalid base64 data; this part cannot be decoded.');return {bytes:new Uint8Array(),valid:false};}
  if(clean.length%4){issue('Base64 padding is missing; a padded decoding is shown.');clean=clean.padEnd(Math.ceil(clean.length/4)*4,'=');}
  try{return {bytes:bytesOf(atob(clean)),valid:true};}catch{issue('Invalid base64 data; this part cannot be decoded.');return {bytes:new Uint8Array(),valid:false};}
 }
 issue('Unsupported content-transfer-encoding '+encoding+'.');return {bytes:new Uint8Array(),valid:false};
}
export function decodeWords(value,issue=()=>{}){
 let out='',from=0,previousEncoded=false;const pattern=/=\?([^?\s]+)\?([bq])\?([^?]*)\?=/gi;
 for(const match of value.matchAll(pattern)){const prefix=value.slice(from,match.index);out+=previousEncoded&&/^[\t\r\n ]*$/.test(prefix)?'':rawText(prefix,issue);let bytes;
  if(match[2].toLowerCase()==='q'){const q=qp(match[3],true);bytes=q.bytes;if(!q.valid)issue('Malformed Q-encoded header.');}
  else{try{bytes=bytesOf(atob(match[3]));}catch{issue('Invalid base64 encoded-word.');out+=match[0];previousEncoded=false;from=match.index+match[0].length;continue;}}
  out+=textDecode(bytes,match[1],issue);previousEncoded=true;from=match.index+match[0].length;
 }
 return out+rawText(value.slice(from),issue);
}
function percentBytes(value){let out='';for(let i=0;i<value.length;i++){if(value[i]==='%'){if(!/^[a-f\d]{2}$/i.test(value.slice(i+1,i+3)))throw new Error('Invalid RFC 2231 percent escape.');out+=String.fromCharCode(parseInt(value.slice(i+1,i+3),16));i+=2;}else out+=value[i];}return out;}
export function parseParameterized(value,issue=()=>{}){
 const segments=splitOutside(withoutComments(value),';'),type=segments.shift().trim().toLowerCase(),raw=new Map(),params=Object.create(null);
 for(const segment of segments){const at=segment.indexOf('=');if(at<1){if(segment.trim())issue('Malformed MIME parameter.');continue;}const key=segment.slice(0,at).trim().toLowerCase();let v=segment.slice(at+1).trim();if(v.startsWith('"')){if(!v.endsWith('"')){issue('Unclosed MIME parameter quote.');continue;}v=v.slice(1,-1).replace(/\\(.)/g,'$1');}if(raw.has(key)){issue('Duplicate MIME parameter '+key+'.');continue;}raw.set(key,v);}
 for(const [key,value]of raw)if(!key.includes('*'))params[key]=decodeWords(value,issue);
 const bases=new Set([...raw.keys()].filter(k=>k.includes('*')).map(k=>k.split('*')[0]));
 for(const base of bases){try{
  let encoded=false,combined='';
  if(raw.has(base+'*')){combined=raw.get(base+'*');encoded=true;}
  else{let found=false;for(let i=0;i<50;i++){const star=base+'*'+i+'*',plain=base+'*'+i;if(!raw.has(star)&&!raw.has(plain)){if([...raw.keys()].some(k=>k.startsWith(base+'*')&&/^\d/.test(k.slice(base.length+1))&&Number.parseInt(k.slice(base.length+1),10)>i))throw new Error('Non-contiguous RFC 2231 continuation.');break;}found=true;const isEncoded=raw.has(star);if(i===0)encoded=isEncoded;combined+=isEncoded?percentBytes(raw.get(star)):raw.get(plain);}if(!found)continue;}
  if(encoded){const first=combined.indexOf("'"),second=combined.indexOf("'",first+1);if(first<1||second<0)throw new Error('Invalid RFC 2231 charset declaration.');const charset=combined.slice(0,first);const content=combined.slice(second+1);params[base]=textDecode(bytesOf(raw.has(base+'*')?percentBytes(content):content),charset,issue);}
  else params[base]=decodeWords(combined,issue);
 }catch(e){issue(base+': '+e.message);}}
 return {type,params};
}
export function parseHeaders(source,issue=()=>{}){
 let match=/\r\n\r\n|\n\n|\r\r/.exec(source),header=match?source.slice(0,match.index):source;
 if(header.length>MAX_HEADERS)throw new Error('Header block exceeds 256 KiB.');
 if(!match)issue('Header/body separator is missing.');
 const headers=[];let current;
 for(const line of header.split(/\r\n|\n|\r/)){
  if(/^[ \t]/.test(line)){if(current){current.value+=' '+line.trim();current.raw+='\r\n'+line;}else issue('Header continuation has no preceding field.');continue;}
  const field=/^([!#$%&'*+\-.^_`|~0-9A-Za-z]+):[ \t]*(.*)$/.exec(line);
  if(!field){if(line.trim())issue('Malformed header line.');current=null;continue;}
  if(headers.length>=2000)throw new Error('Message exceeds 2,000 header fields.');
  if(/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(field[2]))issue('Header contains control characters.');
  current={name:field[1],value:field[2].trim(),raw:line};headers.push(current);
 }
 if(!headers.length)throw new Error('No RFC 5322 headers found. Save the message as .eml.');
 return {headers,body:match?source.slice(match.index+match[0].length):'',rawHeaders:header};
}
const values=(headers,name)=>headers.filter(h=>h.name.toLowerCase()===name).map(h=>h.value);
const first=(headers,name)=>values(headers,name)[0]||'';
export function parseAddresses(value,issue=()=>{}){
 const result=[];
 for(let entry of splitOutside(value,',')){
  if(result.length>=1000){issue('Address list truncated at 1,000 entries.');break;}
  entry=withoutComments(entry).trim();if(!entry)continue;
  if(!entry.startsWith('"'))entry=entry.replace(/^[^<>@"]*:\s*/,'');entry=entry.replace(/;$/,'').trim();if(!entry)continue;
  const bracket=/<([^<>]*)>/.exec(entry),address=rawText((bracket?bracket[1]:entry).trim(),issue);
  const at=address.lastIndexOf('@');let name=bracket?entry.slice(0,bracket.index).trim():'';if(name.startsWith('"')&&name.endsWith('"'))name=name.slice(1,-1).replace(/\\(.)/g,'$1');name=decodeWords(name,issue);
  let domain=at>=0?address.slice(at+1):'';
  if(domain&&!domain.startsWith('[')){try{const u=new URL('http://'+domain);if(u.username||u.password||u.port||u.pathname!=='/'||u.search||u.hash)throw new Error('Invalid address host');domain=u.hostname.toLowerCase();}catch{issue('Unrecognized address domain: '+domain);}}
  if(address&&address!=='<>'&&at<1)issue('Address could not be fully interpreted: '+address);
  result.push({name,address,domain});
 }
 return result;
}
export function mailDate(value){
 const clean=withoutComments(value).trim();
 if(/^\d{4}-\d{2}-\d{2}T.*(?:Z|[+-]\d{2}:?\d{2})$/i.test(clean)){const date=new Date(clean);return Number.isFinite(date.getTime())?date.toISOString():null;}
 const match=/^(?:[A-Za-z]{3},?\s+)?(\d{1,2})\s+([A-Za-z]{3})\s+(\d{2}|\d{4})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?\s+([+-]\d{4}|UT|GMT|EST|EDT|CST|CDT|MST|MDT|PST|PDT)$/i.exec(clean);
 if(!match)return null;const months=['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'],month=months.indexOf(match[2].toLowerCase());let year=Number(match[3]);if(match[3].length===2)year+=year<50?2000:1900;
 const day=Number(match[1]),hour=Number(match[4]),minute=Number(match[5]),second=Number(match[6]||0),zone=match[7].toUpperCase();if(month<0||hour>23||minute>59||second>59)return null;
 const d=new Date(0);d.setUTCFullYear(year,month,day);d.setUTCHours(hour,minute,second,0);if(d.getUTCFullYear()!==year||d.getUTCMonth()!==month||d.getUTCDate()!==day)return null;
 const offsets={UT:0,GMT:0,EST:-300,EDT:-240,CST:-360,CDT:-300,MST:-420,MDT:-360,PST:-480,PDT:-420};let offset=offsets[zone];
 if(offset===undefined){const h=Number(zone.slice(1,3)),m=Number(zone.slice(3));if(h>23||m>59)return null;offset=(h*60+m)*(zone[0]==='-'?-1:1);}
 return new Date(d.getTime()-offset*60000).toISOString();
}
function routing(headers,issue){
 const hops=values(headers,'received').map((raw,index)=>{
  const split=raw.lastIndexOf(';'),date=split<0?'':raw.slice(split+1).trim(),utc=date?mailDate(date):null,clean=withoutComments(split<0?raw:raw.slice(0,split));
  if(date&&!utc)issue('Received header '+(index+1)+' has an unrecognized timestamp.');
  const get=key=>new RegExp('(?:^|\\s)'+key+'\\s+([^\\s;]+)','i').exec(clean)?.[1]||'';
  const ips=receivedIPs(split<0?raw:raw.slice(0,split));
  return {ips,headerOrder:index+1,from:get('from'),by:get('by'),protocol:get('with'),for:get('for'),date,utc,raw};
 }).reverse();
 for(let i=0;i<hops.length;i++){hops[i].hop=i+1;hops[i].delaySeconds=i&&hops[i].utc&&hops[i-1].utc?(Date.parse(hops[i].utc)-Date.parse(hops[i-1].utc))/1000:null;if(hops[i].delaySeconds<0)issue('Received timestamps run backwards between hops '+i+' and '+(i+1)+'; server clocks or headers may differ.');}
 return hops;
}
function authentication(headers){
 const reports=[];
 for(const h of headers){const name=h.name.toLowerCase();if(!['authentication-results','arc-authentication-results','received-spf'].includes(name))continue;
  const clean=withoutComments(h.value),segments=splitOutside(clean,';');
  if(name==='received-spf'){reports.push({header:h.name,server:'Unverified header source',methods:[{method:'spf',result:clean.trim().split(/\s/)[0].toLowerCase(),properties:clean.trim().split(/\s+/).slice(1).join(' ')}],raw:h.value});continue;}
  if(name==='arc-authentication-results'&&/^i\s*=/.test(segments[0]))segments.shift();const server=(segments.shift()||'').trim();const methods=[];
  for(const s of segments){const match=/^\s*([a-z][a-z\d_-]*(?:\/\d+)?)\s*=\s*([a-z][a-z_-]*)\b([\s\S]*)$/i.exec(s);if(match)methods.push({method:match[1].toLowerCase(),result:match[2].toLowerCase(),properties:match[3].trim()});}
  reports.push({header:h.name,server,methods,raw:h.value});
 }
 const signatures=values(headers,'dkim-signature').map(raw=>{const tags=Object.create(null);for(const s of splitOutside(raw,';')){const m=/^\s*([a-z]+)\s*=\s*([\s\S]*)$/i.exec(s);if(m&&!Object.hasOwn(tags,m[1].toLowerCase()))tags[m[1].toLowerCase()]=m[2].trim();}return {domain:tags.d||'',selector:tags.s||'',algorithm:tags.a||'',signedHeaders:tags.h||'',raw};});
 return {reports,signatures};
}
const entities={AMP:'&',LT:'<',GT:'>',QUOT:'"',euro:'€',pound:'£',yen:'¥',ndash:'–',mdash:'—',hellip:'…',lsquo:'‘',rsquo:'’',ldquo:'“',rdquo:'”',amp:'&',lt:'<',gt:'>',quot:'"',apos:"'",nbsp:' ',colon:':',sol:'/',period:'.',commat:'@',Tab:'\t',NewLine:'\n',copy:'©',reg:'®'};
export function decodeEntities(text){return text.replace(/&(#x[a-f\d]+|#\d+|[A-Za-z][A-Za-z\d]+);/gi,(all,key)=>{if(key[0]==='#'){const cp=key[1].toLowerCase()==='x'?parseInt(key.slice(2),16):parseInt(key.slice(1),10);return cp>0&&cp<=0x10ffff&&!(cp>=0xd800&&cp<=0xdfff)?String.fromCodePoint(cp):'�';}return Object.hasOwn(entities,key)?entities[key]:all;});}
export function htmlEvidence(html){
 const links=[],text=[],lower=html.toLowerCase();let at=0,remoteImages=0,limited=false,httpAnchor=false;
 while(at<html.length){const start=html.indexOf('<',at);if(start<0){text.push(decodeEntities(html.slice(at)));break;}text.push(decodeEntities(html.slice(at,start)));
  if(html.startsWith('<!--',start)){const end=html.indexOf('-->',start+4);at=end<0?html.length:end+3;continue;}
  let end=start+1,quote='';for(;end<html.length&&end-start<16384;end++){const c=html[end];if(quote){if(c===quote)quote='';}else if(c==='"'||c==="'")quote=c;else if(c==='>')break;}
  if(end>=html.length||end-start>=16384){text.push(html.slice(start,end));at=end;limited=true;continue;}
  const tag=html.slice(start+1,end),name=/^\s*(\/?)\s*([a-z][a-z\d:-]*)/i.exec(tag);at=end+1;if(!name)continue;const key=name[2].toLowerCase();
  if(!name[1]){
   const attrs=[];const tail=tag.slice(name[0].length);const attr=/([^\s=<>"'`]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?/g;for(const m of tail.matchAll(attr))attrs.push([m[1].toLowerCase(),decodeEntities(m[2]??m[3]??m[4]??'')]);
   if(key==='a'){httpAnchor=attrs.some(([attribute,value])=>attribute==='href'&&/^(?:https?|hxxps?):\/\//i.test(value));if(httpAnchor)text.push(' ');}
   for(const [attribute,value]of attrs){if(!['href','src','action','background','formaction'].includes(attribute)||!value)continue;let label='';if(links.length<1000){if(key==='a'&&attribute==='href'){const close=lower.slice(at,at+2000).indexOf('</a');if(close>=0)label=decodeEntities(html.slice(at,at+close).replace(/<[^>]*>/g,'')).trim();}links.push({url:value,source:key+'['+attribute+']',label});}else limited=true;if(key==='img'&&attribute==='src'&&/^https?:/i.test(value))remoteImages++;}
   if(['script','style','head'].includes(key)){const close=lower.indexOf('</'+key,at);if(close<0)break;const stop=html.indexOf('>',close);at=stop<0?html.length:stop+1;continue;}
  }
  if(name[1]&&key==='a'&&httpAnchor){text.push(' ');httpAnchor=false;}
  if(['br','p','div','tr','li','h1','h2','h3','table'].includes(key))text.push('\n');
 }
 return {text:text.join('').replace(/[ \t]+\n/g,'\n').replace(/\n{3,}/g,'\n\n').trim(),links,remoteImages,limited};
}
function linkInfo(link){
 const raw=link.url.trim(),normalized=raw.replace(/^hxxps:/i,'https:').replace(/^hxxp:/i,'http:');let scheme='',host='',asciiHost='',userinfo=false,notes=[];
 try{const u=new URL(normalized);scheme=u.protocol.slice(0,-1);host=u.hostname;asciiHost=u.hostname;userinfo=Boolean(u.username||u.password);if(userinfo)notes.push('Contains URL user information');if(!['http','https','mailto','cid','tel'].includes(scheme))notes.push('Non-web scheme');if(host.includes('xn--'))notes.push('Internationalized/punycode host');if(link.label&&/^https?:\/\//i.test(link.label)){try{if(new URL(link.label).hostname.toLowerCase()!==host.toLowerCase())notes.push('Displayed URL host differs from destination');}catch{}}}catch{notes.push('Relative or unrecognized URL; no base assumed');}
 return {...link,url:raw,normalized,scheme,host,asciiHost,userinfo,notes};
}
function multipart(body,boundary,issue){
 if(!boundary||boundary.length>70||/[\r\n\0]/.test(boundary))throw new Error('Missing or invalid multipart boundary.');
 const escaped=boundary.replace(/[.*+?^${}()|[\]\\]/g,'\\$&'),pattern=new RegExp('(?:^|\\r\\n|\\n|\\r)--'+escaped+'(--)?[ \\t]*(?:\\r\\n|\\n|\\r|$)','g'),parts=[];let previous=null,closed=false;
 for(const match of body.matchAll(pattern)){if(previous!==null){parts.push(body.slice(previous,match.index));if(parts.length>MAX_PARTS)throw new Error('More than 200 MIME parts.');}if(match[1]){closed=true;break;}previous=match.index+match[0].length;}
 if(!closed){issue('Multipart closing boundary is missing; the message may be truncated.');if(previous!==null)parts.push(body.slice(previous));}
 if(previous===null&&!closed)throw new Error('Multipart boundary was not found.');return parts;
}
export async function parseEML(input,{name='message.eml'}={}){
 if(!globalThis.crypto?.subtle)throw new Error('Local hashing requires HTTPS or localhost in a supported browser.');
 const bytes=input instanceof Uint8Array?input:new Uint8Array(input);if(bytes.length>MAX_EML_BYTES)throw new Error('Open an .eml file up to 25 MiB.');
 if(bytes[0]===0xd0&&bytes[1]===0xcf)throw new Error('Outlook .msg is a different format. Export or save this message as .eml.');
 const issues=[],seenIssues=new Set();let issueCount=0;const issue=value=>{const text=String(value).slice(0,2000);if(seenIssues.has(text))return;seenIssues.add(text);issueCount++;if(issues.length<100)issues.push(text);};
 const source=binary(bytes),root=parseHeaders(source,issue),payloads=new Map(),parts=[],bodies=[],attachments=[],links=[];let work=0,scanned=0,textBytes=0,remoteImages=0;
 async function walk(entity,path,depth){
  scanned+=entity.body.length;if(scanned>MAX_EML_BYTES*4)throw new Error('MIME processing exceeds the 100 MiB work budget.');
  if(depth>MAX_DEPTH)throw new Error('MIME nesting exceeds 20 levels.');if(++work>MAX_PARTS)throw new Error('Message exceeds 200 MIME parts.');
  const local=text=>issue('Part '+path+': '+text),content=parseParameterized(first(entity.headers,'content-type')||'text/plain',local),disposition=parseParameterized(first(entity.headers,'content-disposition'),local),encoding=first(entity.headers,'content-transfer-encoding')||'7bit';
  const filename=disposition.params.filename||content.params.name||'';
  for(const key of ['content-type','content-disposition','content-transfer-encoding'])if(values(entity.headers,key).length>1)local('Multiple '+key+' headers; the first is used.');
  const part={id:path,type:content.type||'text/plain',charset:content.params.charset||'',disposition:disposition.type||'',filename,contentId:first(entity.headers,'content-id').replace(/^<|>$/g,''),encoding,encodedSize:entity.body.length,size:null,decoded:false};parts.push(part);
  if(part.type==='multipart/digest')throw new Error('Multipart digests are not expanded in this version; inspect the original source.');
  if(part.type.startsWith('multipart/')){
   if(!['7bit','8bit','binary',''].includes(encoding.trim().toLowerCase()))throw new Error('Encoded multipart containers are not supported.');
   if(['multipart/signed','multipart/encrypted'].includes(part.type))local('Cryptographic signatures/encryption are present; verification and decryption are not performed.');
   const children=multipart(entity.body,content.params.boundary,local);for(let i=0;i<children.length;i++){try{await walk(parseHeaders(children[i],local),path+'.'+(i+1),depth+1);}catch(e){local('Child '+(i+1)+': '+e.message);}}return;
  }
  const decoded=transfer(entity.body,encoding,local);part.size=decoded.valid?decoded.bytes.length:null;part.decoded=decoded.valid;
  const attachment=Boolean(filename)||part.disposition==='attachment'||!['text/plain','text/html'].includes(part.type);
  if(attachment){part.filename=filename||(part.type==='message/rfc822'?'attached-message.eml':'part-'+path+'.bin');part.sha256=decoded.valid?await sha256(decoded.bytes):null;attachments.push({...part});if(decoded.valid)payloads.set(path,decoded.bytes);if(/pkcs7|pgp-encrypted/.test(part.type))local('Encrypted/signed content is retained as an attachment, not decrypted or signature-verified.');return;}
  if(!decoded.valid)return;
  if(decoded.bytes.length>MAX_BODY){local('Body exceeds 2 MiB; only the first 2 MiB are analysed.');}
  const limited=decoded.bytes.subarray(0,MAX_BODY);textBytes+=limited.length;if(textBytes>8*1024*1024)throw new Error('Decoded message bodies exceed the 8 MiB analysis budget.');
  const body=textDecode(limited,part.charset||'utf-8',local),evidence=part.type==='text/html'?htmlEvidence(body):{text:body,links:[],remoteImages:0};remoteImages+=evidence.remoteImages;if(evidence.limited)local('HTML extraction reached a link or markup limit; inspect HTML source for the remainder.');
  for(const link of evidence.links)if(links.length<1000)links.push(linkInfo({...link,part:path}));
  const urlPattern=/\b(?:https?|hxxps?):\/\/[^\s<>"']+|\bmailto:[^\s<>"']+/gi;
  for(const match of evidence.text.matchAll(urlPattern))if(links.length<1000&&!links.some(l=>l.part===path&&l.url===match[0]))links.push(linkInfo({url:match[0],source:'text',label:'',part:path}));
  bodies.push({id:path,type:part.type,charset:part.charset||'utf-8',text:evidence.text.slice(0,200000),html:part.type==='text/html'?body.slice(0,200000):'',truncated:evidence.text.length>200000||body.length>200000||decoded.bytes.length>MAX_BODY});
 }
 try{await walk(root,'1',0);}catch(e){issue(e.message);}
 if(links.length===1000)issue('Link analysis is limited to the first 1,000 references.');
 const get=name=>decodeWords(first(root.headers,name),issue),from=parseAddresses(first(root.headers,'from'),issue),to=parseAddresses(first(root.headers,'to'),issue),cc=parseAddresses(first(root.headers,'cc'),issue),replyTo=parseAddresses(first(root.headers,'reply-to'),issue),returnPath=parseAddresses(first(root.headers,'return-path'),issue);
 for(const header of ['from','subject','date','message-id','return-path','content-type','content-transfer-encoding'])if(values(root.headers,header).length>1)issue('Multiple '+header+' headers are present; summary uses the first.');
 const date=get('date'),dateUTC=date?mailDate(date):null;if(date&&!dateUTC)issue('Date header has no recognized explicit time zone/date; no local time zone was assumed.');
 const headers=root.headers.map((h,index)=>({id:'header-'+(index+1),name:h.name,value:decodeWords(h.value,issue),raw:rawText(h.raw,issue)})),hops=routing(root.headers,issue),auth=authentication(root.headers),cues=[];
 if(replyTo[0]?.domain&&from[0]?.domain&&replyTo[0].domain!==from[0].domain)cues.push('Reply-To domain differs from From: '+replyTo[0].domain+' versus '+from[0].domain+'.');
 if(returnPath[0]?.domain&&from[0]?.domain&&returnPath[0].domain!==from[0].domain)cues.push('Return-Path domain differs from From; this can be expected for mailing services.');
 if(remoteImages)cues.push(remoteImages+' remote image references found; no images were loaded.');
 if(links.some(l=>l.notes.includes('Displayed URL host differs from destination')))cues.push('At least one displayed URL uses a different host from its destination.');
 if(!from.length)issue('From header is missing or empty.');
 for(const header of root.headers)if(['list-unsubscribe','content-location','list-archive','list-help'].includes(header.name.toLowerCase()))for(const match of decodeWords(header.value,issue).matchAll(/(?:https?:\/\/|mailto:)[^\s<>"']+/gi))if(links.length<1000)links.push(linkInfo({url:match[0],source:'header '+header.name,label:'',part:'headers'}));
 const report={file:name,size:bytes.length,sha256:await sha256(bytes),subject:get('subject'),from,to,cc,replyTo,returnPath,date,dateUTC,messageId:get('message-id'),headers,hops,authentication:auth,parts,bodies,attachments,links,cues,issues,issueCount,rawHeaders:rawText(root.rawHeaders,issue),rawPreview:rawText(source.slice(0,256*1024),()=>{}),rawTruncated:source.length>256*1024};
 // Header/preview decoding above can add issues; capture the final total.
 enrichInvestigation(report,{parseAddresses:value=>parseAddresses(binary(new TextEncoder().encode(value))),issue});report.issueCount=issueCount;return {report,payloads};
}
