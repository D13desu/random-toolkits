// Independent, bounded EVTX 3.1/3.2 and BinXML reader. No third-party parser.
// Format references and supported features are documented in README.md.
const utf16 = new TextDecoder('utf-16le', { fatal: true, ignoreBOM: true });
const namePattern = /^[\p{L}_][\p{L}\p{N}_.:\-]*$/u;
export const MAX_EVTX_BYTES = 50 * 1024 * 1024;
const hex = bytes => Array.from(bytes, b => b.toString(16).padStart(2, '0')).join('');
export function escapeXML(value) {
  const text=String(value);
  for(const char of text){const n=char.codePointAt(0);if(n<32&&![9,10,13].includes(n)||n>=0xd800&&n<=0xdfff||n===0xfffe||n===0xffff)throw new Error('Value contains characters invalid in XML 1.0.');}
  return text.replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&apos;'}[c]));
}
export function fileTime(value) {
  const ticks = value - 116444736000000000n;
  const ms = ticks / 10000n - (ticks < 0n && ticks % 10000n ? 1n : 0n);
  const date = new Date(Number(ms));
  if (!Number.isFinite(date.getTime())) throw new Error('Invalid FILETIME.');
  return date.toISOString().replace(/\.\d{3}Z$/, '.' + ((ticks % 10000000n + 10000000n) % 10000000n).toString().padStart(7, '0') + 'Z');
}
const crcTable = Uint32Array.from({ length: 256 }, (_, value) => {
  for (let i=0;i<8;i++) value = value & 1 ? 0xedb88320 ^ (value >>> 1) : value >>> 1;
  return value >>> 0;
});
export function crc32(bytes) { let crc=0xffffffff; for(const b of bytes) crc=crcTable[(crc^b)&255]^(crc>>>8); return (crc^0xffffffff)>>>0; }
class Reader {
  constructor(bytes, start=0, end=bytes.length) { this.bytes=bytes; this.view=new DataView(bytes.buffer,bytes.byteOffset,bytes.byteLength); this.pos=start; this.end=end; }
  need(n) { if (!Number.isInteger(n) || n<0 || this.pos<0 || this.pos+n>this.end) throw new Error('Data extends beyond its containing record.'); }
  take(n) { this.need(n); const b=this.bytes.subarray(this.pos,this.pos+n); this.pos+=n; return b; }
  u8() {this.need(1);return this.view.getUint8(this.pos++);}
  u16() {this.need(2);const n=this.view.getUint16(this.pos,true);this.pos+=2;return n;}
  u32() {this.need(4);const n=this.view.getUint32(this.pos,true);this.pos+=4;return n;}
  text(n) { return utf16.decode(this.take(n*2)); }
}
class BinXML {
  constructor(chunk) { this.bytes=chunk; this.view=new DataView(chunk.buffer,chunk.byteOffset,chunk.length); this.names=new Map(); this.templates=new Map(); this.busy=new Set(); this.tokens=0; this.expansion=0; }
  token(r) {const t=r.u8();if(t&0xb0 || t&64 && ![1,5,6,7,8,9].includes(t&15))throw new Error('Unsupported BinXML token flags.');return t;}
  name(r) {
    const offset=r.u32();
    if(offset<512 || offset+10>this.bytes.length) throw new Error('Invalid BinXML name reference.');
    if(!this.names.has(offset)) {
      const n=new Reader(this.bytes,offset); n.take(6); const count=n.u16();
      if(count>512) throw new Error('XML name is too long.');
      const value=n.text(count); if(n.u16()!==0 || !namePattern.test(value)) throw new Error('Invalid XML name.');
      this.names.set(offset,{value,end:n.pos});
    }
    const name=this.names.get(offset);
    if(offset===r.pos){r.pos=name.end;r.need(0);} else if(offset>r.pos) throw new Error('Forward BinXML name reference is unsupported.');
    return name.value;
  }
  fragment(r, dependency=false, depth=0) {
    if(depth>64) throw new Error('BinXML nesting exceeds 64 levels.');
    const nodes=[];
    while(r.pos<r.end) {
      if(++this.tokens>100000) throw new Error('BinXML token budget exceeded.');
      const token=this.token(r),kind=token&15;
      if(kind===0) break;
      if(kind===15) { if(r.u8()!==1 || r.u8()!==1 || r.u8()!==0) throw new Error('Unsupported BinXML fragment version.'); continue; }
      if(kind===1) nodes.push(this.element(r,token,dependency,depth+1));
      else if(kind===12) nodes.push(...this.instance(r,depth+1));
      else throw new Error('Unsupported root BinXML token 0x'+token.toString(16)+'.');
    }
    return nodes;
  }
  element(r,token,dependency,depth) {
    if(depth>64 || ++this.tokens>100000) throw new Error('BinXML nesting/token budget exceeded.');
    if(dependency) r.u16();
    const size=r.u32(),limit=r.pos+size;
    if(limit>r.end) throw new Error('Invalid BinXML element length.');
    const name=this.name(r),attributes=[];
    if(token&64) {
      const length=r.u32(),end=r.pos+length;
      if(end>limit) throw new Error('Invalid BinXML attribute length.');
      while(r.pos<end) {
        if((this.token(r)&15)!==6) throw new Error('Invalid BinXML attribute token.');
        const key=this.name(r),values=[];
        while(r.pos<end && (r.bytes[r.pos]&15)!==6) values.push(this.value(r,dependency,depth+1));
        if(attributes.some(a=>a.name===key)) throw new Error('Duplicate XML attribute.');
        attributes.push({name:key,values});
      }
      if(r.pos!==end) throw new Error('Attribute list overrun.');
    }
    const close=r.u8(),children=[];
    if(close!==2 && close!==3) throw new Error('Invalid BinXML start-tag closure.');
    if(close===2) {
      let ended=false;
      while(r.pos<limit) {
        const next=r.bytes[r.pos]&15;
        if(next===4){if(this.token(r)!==4)throw new Error('Invalid end tag.');ended=true;break;}
        if(next===1){const t=this.token(r);children.push(this.element(r,t,dependency,depth+1));}
        else children.push(this.value(r,dependency,depth+1));
      }
      if(!ended) throw new Error('Missing BinXML end tag.');
    }
    if(r.pos!==limit) throw new Error('BinXML element size does not match its tokens.');
    return {name,attributes,children};
  }
  value(r,dependency,depth) {
    if(depth>64 || ++this.tokens>100000) throw new Error('BinXML nesting/token budget exceeded.');
    const token=this.token(r),kind=token&15;
    if(kind===5){if(r.u8()!==1)throw new Error('Unsupported literal BinXML value.');return r.text(r.u16());}
    if(kind===13 || kind===14) return {sub:r.u16(),type:r.u8(),optional:kind===14};
    if(kind===8) return String.fromCharCode(r.u16());
    if(kind===9){const name=this.name(r);if(!Object.hasOwn({amp:1,lt:1,gt:1,apos:1,quot:1},name))throw new Error('Unknown XML entity.');return {amp:'&',lt:'<',gt:'>',apos:"'",quot:'"'}[name];}
    if(kind===7)return r.text(r.u16());
    if(kind===12) return {nodes:this.instance(r,depth+1)};
    throw new Error('Unsupported BinXML value token 0x'+token.toString(16)+'.');
  }
  instance(r,depth) {
    if(depth>64) throw new Error('Template nesting exceeds 64 levels.');
    if(r.u8()!==1) throw new Error('Unsupported template instance version.');
    r.u32(); const offset=r.u32();
    if(offset<512 || offset+24>this.bytes.length || this.busy.has(offset)) throw new Error('Invalid or cyclic template reference.');
    const header=new Reader(this.bytes,offset);header.take(20);const size=header.u32(),end=header.pos+size;
    if(end>this.bytes.length) throw new Error('Template extends beyond its chunk.');
    if(!this.templates.has(offset)) {
      this.busy.add(offset);
      try {const source=new Reader(this.bytes,header.pos,end);this.templates.set(offset,this.fragment(source,true,depth+1));}
      finally {this.busy.delete(offset);}
    }
    if(offset===r.pos){r.pos=end;r.need(0);} else if(offset>r.pos)throw new Error('Forward template reference is unsupported.');
    const count=r.u32();if(count>4096)throw new Error('Too many template substitutions.');
    const descriptors=[];
    for(let i=0;i<count;i++){const size=r.u16(),type=r.u8();if(r.u8()!==0)throw new Error('Unsupported substitution flags.');descriptors.push({size,type});}
    const values=descriptors.map(d=>({type:d.type,value:this.typed(r.take(d.size),d.type,depth+1)}));
    return this.resolve(this.templates.get(offset),values,depth+1);
  }
  typed(bytes,type,depth) {
    if(depth>64) throw new Error('Substitution nesting exceeds 64 levels.');
    const v=new DataView(bytes.buffer,bytes.byteOffset,bytes.length),n=bytes.length;
    const sizes={3:1,4:1,5:2,6:2,7:4,8:4,9:8,10:8,11:4,12:8,13:4,15:16,17:8,18:16,20:4,21:8};
    if(type&128) {
      const base=type&127;
      if(base===1 || base===2) {
        const text=base===1?utf16.decode(bytes):this.ansi(bytes);
        return text.replace(/\0$/,'').split('\0');
      }
      const size=sizes[base];if(!size || n%size)throw new Error('Unsupported or invalid substitution array type.');
      return Array.from({length:n/size},(_,i)=>this.typed(bytes.subarray(i*size,(i+1)*size),base,depth+1));
    }
    if(type===0)return null;
    if(sizes[type] && n!==sizes[type])throw new Error('Invalid typed substitution length.');
    switch(type) {
      case 1:return utf16.decode(bytes).replace(/\0$/,'');
      case 2:return this.ansi(bytes).replace(/\0$/,'');
      case 3:return String(v.getInt8(0));case 4:return String(v.getUint8(0));
      case 5:return String(v.getInt16(0,true));case 6:return String(v.getUint16(0,true));
      case 7:return String(v.getInt32(0,true));case 8:return String(v.getUint32(0,true));
      case 9:return v.getBigInt64(0,true).toString();case 10:return v.getBigUint64(0,true).toString();
      case 11:case 12:{const n=type===11?v.getFloat32(0,true):v.getFloat64(0,true);return n===Infinity?'INF':n===-Infinity?'-INF':String(n);}
      case 13:{const b=v.getUint32(0,true);if(b>1)throw new Error('Invalid boolean.');return b?'true':'false';}
      case 14:return hex(bytes);
      case 15:return '{'+v.getUint32(0,true).toString(16).padStart(8,'0')+'-'+v.getUint16(4,true).toString(16).padStart(4,'0')+'-'+v.getUint16(6,true).toString(16).padStart(4,'0')+'-'+hex(bytes.subarray(8,10))+'-'+hex(bytes.subarray(10))+'}';
      case 16:if(n===4)return '0x'+v.getUint32(0,true).toString(16);if(n===8)return '0x'+v.getBigUint64(0,true).toString(16);throw new Error('Invalid size value.');
      case 17:return fileTime(v.getBigUint64(0,true));
      case 18:{const a=Array.from({length:8},(_,i)=>v.getUint16(i*2,true));const text=`${a[0].toString().padStart(4,'0')}-${String(a[1]).padStart(2,'0')}-${String(a[3]).padStart(2,'0')}T${String(a[4]).padStart(2,'0')}:${String(a[5]).padStart(2,'0')}:${String(a[6]).padStart(2,'0')}.${String(a[7]).padStart(3,'0')}Z`;if(!Number.isFinite(Date.parse(text)))throw new Error('Invalid SYSTEMTIME.');return text;}
      case 19:{if(n<8 || n!==8+bytes[1]*4)throw new Error('Invalid SID.');let authority=0n;for(let i=2;i<8;i++)authority=(authority<<8n)+BigInt(bytes[i]);return 'S-'+bytes[0]+'-'+authority+Array.from({length:bytes[1]},(_,i)=>'-'+v.getUint32(8+i*4,true)).join('');}
      case 20:return '0x'+v.getUint32(0,true).toString(16);
      case 21:return '0x'+v.getBigUint64(0,true).toString(16);
      case 33:{const start=bytes.byteOffset-this.bytes.byteOffset;return {nodes:this.resolve(this.fragment(new Reader(this.bytes,start,start+n),false,depth+1),[],depth+1)};}
      default:throw new Error('Unsupported substitution type 0x'+type.toString(16)+'.');
    }
  }
  ansi(bytes) {if(bytes.some(b=>b>127))throw new Error('Non-ASCII ANSI code pages are not yet supported.');return new TextDecoder().decode(bytes);}
  resolve(nodes,values,depth) {
    if(depth>64)throw new Error('Expanded XML nesting exceeds 64 levels.');
    const value=part=> {
      if(typeof part==='string' || part.nodes)return part;
      if(part.sub>=values.length)throw new Error('Missing template substitution.');
      const item=values[part.sub];
      if(item.type!==0 && (item.type&127)!==(part.type&127) && !((part.type&127)===16 && [20,21,148,149].includes(item.type)))throw new Error('Template substitution type mismatch.');
      return item.value;
    };
    const result=[];
    for(const node of nodes) {
      if(++this.expansion>100000)throw new Error('Expanded XML node budget exceeded.');
      if(typeof node==='string' || node.resolved){result.push(node);continue;}
      if(!node.name){const v=value(node);if(v?.nodes)result.push(...v.nodes);else if(v!==null)result.push(String(v));continue;}
      const attrs=[];
      for(const a of node.attributes){const vs=a.values.map(value);if(vs.some(v=>v===null))continue;if(vs.some(v=>Array.isArray(v)||v?.nodes))throw new Error('Complex attribute substitution is unsupported.');attrs.push({name:a.name,value:vs.join('')});}
      if(node.children.some(c=>c?.optional && values[c.sub]?.type===0))continue;
      const arrayChild=node.children.find(c=>c && Object.hasOwn(c,'sub') && Array.isArray(values[c.sub]?.value));
      if(arrayChild && node.children.length!==1)throw new Error('Mixed array substitution is unsupported.');
      const choices=arrayChild?(values[arrayChild.sub].value.length?values[arrayChild.sub].value:['']):[null];
      for(const choice of choices) {
        if(++this.expansion>100000)throw new Error('Expanded XML node budget exceeded.');
        const children=[];
        for(const c of node.children) {
          if(c.name)children.push(...this.resolve([c],values,depth+1));
          else {const v=c===arrayChild?choice:value(c);if(v?.nodes)children.push(...v.nodes);else if(v!==null)children.push(String(v));}
        }
        result.push({name:node.name,attributes:attrs,children,resolved:true});
      }
    }
    return result;
  }
  record(start,end) {this.tokens=0;this.expansion=0;const r=new Reader(this.bytes,start,end);const nodes=this.fragment(r);return this.resolve(nodes,[],0);}
}
export function xmlText(nodes) {
  const pieces=[];let size=0;
  const put=text=>{size+=text.length;if(size>1024*1024)throw new Error('Decoded event exceeds 1 MiB.');pieces.push(text);};
  const walk=(nodes,depth)=>{
    if(depth>64)throw new Error('XML nesting exceeds 64 levels.');
    for(const n of nodes){
      if(typeof n==='string'){put(escapeXML(n));continue;}
      put('<'+n.name);
      for(const a of n.attributes)put(' '+a.name+'="'+escapeXML(a.value)+'"');
      if(n.children.length){put('>');walk(n.children,depth+1);put('</'+n.name+'>');}else put('/>');
    }
  };
  walk(nodes,0);return pieces.join('');
}

function eventFields(nodes) {
  const event=nodes.find(n=>n.name==='Event');if(!event)throw new Error('Decoded record has no Event element.');
  const system=event.children.find(n=>n.name==='System');if(!system)throw new Error('Decoded event has no System element.');
  const get=name=>system.children.find(n=>n.name===name);
  const text=name=>(get(name)?.children||[]).filter(n=>typeof n==='string').join('');
  const attr=(name,key)=>get(name)?.attributes.find(a=>a.name===key)?.value||'';
  return {eventRecordId:text('EventRecordID'),eventId:text('EventID'),level:text('Level'),provider:attr('Provider','Name'),time:attr('TimeCreated','SystemTime'),computer:text('Computer'),channel:text('Channel'),user:attr('Security','UserID')};
}
export function readEVTXHeader(bytes) {
  if(bytes.length<4096 || new TextDecoder().decode(bytes.subarray(0,8))!=='ElfFile\0')throw new Error('Not a complete EVTX file header.');
  const v=new DataView(bytes.buffer,bytes.byteOffset,bytes.length);
  if(v.getUint16(38,true)!==3 || ![1,2].includes(v.getUint16(36,true)) || v.getUint16(40,true)!==4096 || v.getUint32(32,true)!==128)throw new Error('Only standard EVTX 3.1 and 3.2 files are supported.');
  return {chunks:v.getUint16(42,true),checksumOK:crc32(bytes.subarray(0,120))===v.getUint32(124,true),dirty:Boolean(v.getUint32(120,true)&1)};
}
export function parseEVTXChunk(bytes,{onRecord=()=>{},onError=()=>{}}={}) {
  if(bytes.every(b=>b===0))return;
  if(bytes.length<512 || new TextDecoder().decode(bytes.subarray(0,8))!=='ElfChnk\0')throw new Error('Invalid or truncated EVTX chunk header.');
  const v=new DataView(bytes.buffer,bytes.byteOffset,bytes.length),last=v.getUint32(44,true),free=v.getUint32(48,true);
  if(v.getUint32(40,true)!==128 || last && (last<512 || last>=65536) || free<512 || free>65536)throw new Error('Invalid EVTX chunk offsets.');
  const header=new Uint8Array(504);header.set(bytes.subarray(0,120));header.set(bytes.subarray(128,512),120);
  if(crc32(header)!==v.getUint32(124,true))onError('Chunk header checksum mismatch.');
  if(free<=bytes.length && crc32(bytes.subarray(512,free))!==v.getUint32(52,true))onError('Chunk record checksum mismatch.');
  if(bytes.length<65536)onError('Truncated chunk: results may be incomplete.');
  const decoder=new BinXML(bytes);
  for(let offset=512;last && offset<=last;) {
    if(offset+28>Math.min(free,bytes.length) || v.getUint32(offset,true)!==0x2a2a)throw new Error('Invalid/truncated record framing at chunk offset '+offset+'.');
    const size=v.getUint32(offset+4,true);
    if(size<28 || offset+size>Math.min(free,bytes.length) || v.getUint32(offset+size-4,true)!==size)throw new Error('Invalid/truncated record size at chunk offset '+offset+'.');
    const recordId=v.getBigUint64(offset+8,true).toString();
    try {
      const nodes=decoder.record(offset+24,offset+size-4),xml=xmlText(nodes);
      if(xml.length>1024*1024)throw new Error('Decoded event exceeds 1 MiB.');
      onRecord({...eventFields(nodes),recordId,written:fileTime(v.getBigUint64(offset+16,true)),xml});
    }catch(error){onError('Record '+recordId+': '+error.message);}
    offset+=size;
  }
}
