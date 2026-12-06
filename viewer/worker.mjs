import {readEVTXHeader,parseEVTXChunk,MAX_EVTX_BYTES} from './evtx.mjs';
import {decodeText,detectDelimiter,csvRows,logLines,logLevel} from './text-readers.mjs';
import {EvidenceStore,levelName} from './data.mjs';
let store;
const progress=(id,text)=>self.postMessage({id,progress:text});
self.onmessage=async({data:{id,action,payload}})=>{
 try{
  let result;
  if(action==='load'){
   const {kind,files,delimiter,header}=payload;
   if(!['evtx','logs','csv'].includes(kind))throw new Error('Choose a supported viewer.');
   if(!files.length || files.length>8 || files.some(f=>f.size>MAX_EVTX_BYTES) || files.reduce((a,f)=>a+f.size,0)>100*1024*1024)throw new Error('Choose up to 8 files, 50 MiB each and 100 MiB combined.');
   if(kind==='csv'&&files.length!==1)throw new Error('Open one CSV/TSV file at a time.');
   store=new EvidenceStore(kind);
   for(let index=0;index<files.length;index++){
    const file=files[index],source=String(index),before=store.records.length;
    progress(id,'Reading '+file.name+'…');
    try{
     if(kind==='evtx'){
      const head=readEVTXHeader(new Uint8Array(await file.slice(0,4096).arrayBuffer()));
      if(Math.ceil((file.size-4096)/65536)<head.chunks){store.partial=true;store.issue(file.name+': file is missing declared chunks.');}
      if(!head.checksumOK)store.issue(file.name+': file header checksum mismatch.');
      if(head.dirty)store.issue(file.name+': marked dirty; this may be an unclean or incomplete capture.');
      for(let offset=4096;offset<file.size&&!store.limited;offset+=65536){
       progress(id,file.name+' · chunk '+(1+(offset-4096)/65536)+'/'+Math.ceil((file.size-4096)/65536));
       const chunk=new Uint8Array(await file.slice(offset,offset+65536).arrayBuffer());
       try{parseEVTXChunk(chunk,{onRecord:r=>{if(!store.add({...r,level:levelName(r.level),kind,source,file:file.name,time:r.time||r.written}))throw new Error('Result limit reached.');},onError:e=>store.issue(file.name+' · chunk '+(1+(offset-4096)/65536)+': '+e)});}catch(e){store.issue(file.name+': '+e.message);}
      }
     }else{
      const text=decodeText(new Uint8Array(await file.arrayBuffer()));
      if(kind==='logs')for(const r of logLines(text)){
       if(r.text.length>1024*1024)throw new Error('Log line exceeds 1 MiB.');
       const iso=r.text.match(/^\s*\[?(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:?\d{2}))/)?.[1];
       if(!store.add({...r,level:logLevel(r.text),time:iso&&Number.isFinite(Date.parse(iso))?iso:'',kind,source,file:file.name}))break;
      }else{
       let rowNumber=0,width=0;const separator=delimiter==='auto'?detectDelimiter(text):delimiter;
       for(const values of csvRows(text,separator)){
        rowNumber++;if(values.length>100)throw new Error('CSV tables are limited to 100 columns.');
        if(rowNumber===1&&header){if(values.some(v=>v.length>512))throw new Error('CSV column names are limited to 512 characters.');store.columns=values.map((v,i)=>v||'Column '+(i+1));width=values.length;continue;}
        if(!width){width=values.length;store.columns=values.map((_,i)=>'Column '+(i+1));}
        if(values.length!==width)store.issue(file.name+': row '+rowNumber+' has '+values.length+' fields; expected '+width+'.');
        while(store.columns.length<values.length)store.columns.push('Column '+(store.columns.length+1));
        if(!store.add({values,line:rowNumber,kind,source,file:file.name}))break;
       }
      }
     }
    }catch(error){store.partial=true;store.issue(file.name+': '+error.message);}
    if(store.records.length===before)store.issue(file.name+': no supported records found.');
    if(store.limited)break;
   }
   result={loaded:store.records.length,columns:store.columns,issues:store.issues,issueCount:store.issueCount,partial:store.partial,sources:files.map((f,i)=>({id:String(i),name:f.name})),page:store.page({order:kind==='evtx'?'newest':'source'})};
  }else{
   if(!store)throw new Error('Open files first.');
   if(action==='query')result=store.page(payload.query,payload.page);
   else if(action==='detail')result=store.detail(payload.id);
   else if(action==='export')result=store.export(payload.query,payload.format);
   else throw new Error('Unsupported operation.');
  }
  self.postMessage({id,result});
 }catch(error){self.postMessage({id,error:error.message||'Unable to read this file.'});}
};
