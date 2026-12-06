import {csvCell} from './text-readers.mjs';
export const MAX_RECORDS=50000,MAX_DECODED_BYTES=64*1024*1024;
export const levelName=value=>({'0':'LogAlways','1':'Critical','2':'Error','3':'Warning','4':'Information','5':'Verbose'}[value]||String(value||''));
export class EvidenceStore {
  constructor(kind){this.kind=kind;this.records=[];this.bytes=0;this.columns=[];this.issues=[];this.issueCount=0;this.partial=false;this.limited=false;}
  issue(message){this.issueCount++;if(this.issues.length<30)this.issues.push(message);}
  add(record){const bytes=2*(record.xml?.length||record.text?.length||JSON.stringify(record.values||[]).length);
    if(this.records.length>=MAX_RECORDS || this.bytes+bytes>MAX_DECODED_BYTES){this.partial=true;this.limited=true;return false;}
    this.bytes+=bytes;record.id=this.records.length;this.records.push(record);return true;}
  matches(r,q){
    if(q.source && r.source!==q.source)return false;
    if(q.level && r.level!==q.level)return false;
    if(q.eventId && r.eventId!==q.eventId.trim())return false;
    if(q.provider && !(r.provider||'').toLowerCase().includes(q.provider.toLowerCase()))return false;
    if(q.from || q.to){const n=Date.parse(r.time||'');if(!Number.isFinite(n))return false;if(q.from&&n<Date.parse(q.from))return false;if(q.to&&n>Date.parse(q.to))return false;}
    if(q.search){const hay=[r.file,r.provider,r.computer,r.channel,r.eventId,r.xml,r.text,...(r.values||[])].filter(v=>v!=null).join(' ').toLowerCase();if(!hay.includes(q.search.toLowerCase()))return false;}
    return true;
  }
  query(q={}) {
    const rows=this.records.filter(r=>this.matches(r,q));
    if(q.order==='newest'||q.order==='oldest')rows.sort((a,b)=>{const x=Date.parse(a.time),y=Date.parse(b.time);if(!Number.isFinite(x))return Number.isFinite(y)?1:a.id-b.id;if(!Number.isFinite(y))return -1;return (q.order==='newest'?y-x:x-y)||a.id-b.id;});
    else if(Number.isInteger(q.column))rows.sort((a,b)=>String(a.values?.[q.column]??'').localeCompare(String(b.values?.[q.column]??''),undefined,{numeric:true})*(q.reverse?-1:1)||a.id-b.id);
    return rows;
  }
  page(q,page=0){const rows=this.query(q),pages=Math.max(1,Math.ceil(rows.length/100));page=Math.max(0,Math.min(pages-1,Number.isInteger(page)?page:0));return {total:rows.length,pages,page,rows:rows.slice(page*100,page*100+100).map(r=>({id:r.id,source:r.source,file:r.file,time:r.time||'',level:r.level||'',eventId:r.eventId||'',provider:r.provider||'',computer:r.computer||'',line:r.line,values:r.values?.map(v=>v.slice(0,500)),text:r.text?.slice(0,500)}))};}
  detail(id){const r=this.records[id];if(!r)throw new Error('No such record.');return {...r,context:this.kind==='logs'?this.records.slice(Math.max(0,id-5),id+6).filter(n=>n.source===r.source).map(n=>({line:n.line,text:n.text})):undefined};}
  export(q,format){const rows=this.query(q);let text;
    if(format==='json'){const records=rows.map(({id,...r})=>r);text=JSON.stringify(this.kind==='csv'?{columns:this.columns,records}:records,null,2);}
    else{const heads=this.kind==='csv'?['Source',...this.columns]:this.kind==='logs'?['Source','Line','Time','Level','Text']:['Source','Time','Level','Provider','Event ID','Computer','Record ID','Decoded XML'];text=[heads.map(csvCell).join(','),...rows.map(r=>(this.kind==='csv'?[r.file,...r.values]:this.kind==='logs'?[r.file,r.line,r.time,r.level,r.text]:[r.file,r.time,r.level,r.provider,r.eventId,r.computer,r.eventRecordId||r.recordId,r.xml]).map(csvCell).join(','))].join('\r\n');}
    if(text.length>32*1024*1024 || new TextEncoder().encode(text).length>32*1024*1024)throw new Error('Export exceeds 32 MiB. Narrow the filters.');
    return new Blob([text],{type:format==='json'?'application/json':'text/csv;charset=utf-8'});
  }
}
