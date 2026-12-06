import {parseEML,MAX_EML_BYTES} from './parser.mjs';
let analysis=null,source=null;
self.onmessage=async({data:{id,action,payload}})=>{
 try{
  let result;
  if(action==='open'){
   const file=payload.file;if(!file||file.size>MAX_EML_BYTES)throw new Error('Choose an .eml file up to 25 MiB.');
   source=file;analysis=await parseEML(new Uint8Array(await file.arrayBuffer()),{name:file.name});result=analysis.report;
  }else if(!analysis)throw new Error('Open a message first.');
  else if(action==='attachment'){const bytes=analysis.payloads.get(payload.id);if(!bytes)throw new Error('This part was not decoded and cannot be extracted.');result=new Blob([bytes],{type:'application/octet-stream'});}
  else if(action==='source')result=source;
  else if(action==='report')result=new Blob([JSON.stringify(analysis.report,null,2)],{type:'application/json'});
  else throw new Error('Unknown analyser operation.');
  self.postMessage({id,result});
 }catch(error){self.postMessage({id,error:error.message||'Unable to parse this message.'});}
};
