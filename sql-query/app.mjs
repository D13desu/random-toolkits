import {catalog,categories,defaults,buildSql} from './engine.mjs';
const $=id=>document.getElementById(id);
let snippet,inputs=new Map(),currentSql='';
for(const category of categories)$('category').add(new Option(category.Title,category.Id));
function renderTemplates(){
 $('preset').replaceChildren();
 for(const q of catalog.filter(q=>q.Category===$('category').value))$('preset').add(new Option(q.Title+(q.Type==='MODIFICATION'?' · MODIFICATION':''),q.Id));
 renderParameters();
}
function renderParameters(){
 snippet=catalog.find(q=>q.Id===$('preset').value);inputs=new Map();$('parameters').replaceChildren();
 const values=defaults(snippet.Id);
 for(const p of snippet.Parameters){
  const label=document.createElement('label');label.htmlFor=`parameter-${p.Name}`;label.textContent=p.Name;
  const input=document.createElement(p.Kind==='Enum'?'select':'input');input.id=label.htmlFor;
  if(p.Kind==='Enum')for(const option of p.AllowedValues)input.add(new Option(option,option));
  else{input.type='text';input.autocomplete='off';input.spellcheck=false;input.maxLength=p.Kind==='Identifier'?128:4096;if(['Integer','Decimal'].includes(p.Kind))input.inputMode=p.Kind==='Integer'?'numeric':'decimal';}
  input.value=values[p.Name];input.addEventListener('input',update);input.addEventListener('change',update);inputs.set(p.Name,input);
  const hint=document.createElement('p');hint.className='parameter-hint';
  hint.textContent=(p.Kind||'Identifier')+(p.Min!=null?` · min ${p.Min}`:'')+(p.Max!=null?` · max ${p.Max}`:'');
  $('parameters').append(label,input,hint);
 }
 $('no-parameters').hidden=snippet.Parameters.length>0;update();
}
function update(){
 currentSql='';$('query').value='';$('copy').disabled=true;$('status').textContent='';$('error').hidden=true;$('error').textContent='';
 $('query-title').textContent=snippet.Title;$('description').textContent=snippet.Description;
 $('type').textContent=snippet.Type;$('type').classList.toggle('change',snippet.Type==='MODIFICATION');$('modification').hidden=snippet.Type!=='MODIFICATION';
 for(const [id,key] of [['scope','Scope'],['permissions','Permissions'],['compatibility','Compatibility'],['cost','Cost']])$(id).textContent=snippet[key];
 // The catalog is maintained in the repository; restrict documentation navigation too.
 let doc=null;try{const url=new URL(snippet.Docs);if(url.protocol==='https:'&&url.hostname==='learn.microsoft.com')doc=url.href;}catch{}
 $('reference-row').hidden=!doc;if(doc)$('reference').href=doc;else $('reference').removeAttribute('href');
 try{currentSql=buildSql(snippet.Id,Object.fromEntries([...inputs].map(([key,input])=>[key,input.value]))).sql;$('query').value=currentSql;$('copy').disabled=false;}
 catch(e){$('error').textContent=e.message;$('error').hidden=false;}
}
$('category').addEventListener('change',renderTemplates);$('preset').addEventListener('change',renderParameters);
$('copy').addEventListener('click',async()=>{
 if(!currentSql)return;
 try{await navigator.clipboard.writeText(currentSql);$('status').textContent='SQL copied. Review the query and target in your SQL client before running it.';}
 catch{$('query').focus();$('query').select();$('status').textContent='Clipboard unavailable. The SQL is selected for manual copying.';}
});
$('reset').addEventListener('click',()=>{$('category').selectedIndex=0;renderTemplates();});
renderTemplates();
