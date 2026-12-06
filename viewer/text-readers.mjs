// Local text codecs and a small strict RFC 4180-style delimited-text reader.
export function decodeText(bytes) {
  let encoding='utf-8',offset=0;
  if(bytes[0]===255&&bytes[1]===254){encoding='utf-16le';offset=2;}
  else if(bytes[0]===254&&bytes[1]===255){encoding='utf-16be';offset=2;}
  else if(bytes[0]===239&&bytes[1]===187&&bytes[2]===191)offset=3;
  let text;
  try{text=new TextDecoder(encoding,{fatal:true,ignoreBOM:true}).decode(bytes.subarray(offset));}catch{throw new Error('Use UTF-8 or UTF-16 with a byte-order mark.');}
  if(text.includes('\0'))throw new Error('This appears to be binary data, not a text file.');
  return text;
}
export function detectDelimiter(text) {
  const counts={',':0,';':0,'\t':0};let quoted=false;
  for(let i=0;i<Math.min(text.length,65536);i++) {
    const c=text[i];if(c==='"'){if(quoted&&text[i+1]==='"'){i++;continue;}quoted=!quoted;}
    if(!quoted){if(c==='\n'||c==='\r')break;if(Object.hasOwn(counts,c))counts[c]++;}
  }
  return Object.keys(counts).sort((a,b)=>counts[b]-counts[a])[0];
}
export function* csvRows(text,delimiter=',') {
  if(![',',';','\t'].includes(delimiter))throw new Error('Unsupported delimiter.');
  let row=[],value='',quoted=false,closed=false,started=false;
  for(let i=0;i<text.length;i++) {
    const c=text[i];started=true;
    if(quoted){if(c==='"'){if(text[i+1]==='"'){value+='"';i++;}else{quoted=false;closed=true;}}else value+=c;}
    else if(c===delimiter){row.push(value);value='';closed=false;}
    else if(c==='\r'||c==='\n'){if(c==='\r'&&text[i+1]==='\n')i++;row.push(value);if(row.length>100)throw new Error('CSV tables are limited to 100 columns.');yield row;row=[];value='';closed=false;started=false;}
    else if(c==='"'){if(value||closed)throw new Error('Unexpected quote in an unquoted CSV field.');quoted=true;}
    else {if(closed)throw new Error('Unexpected data after a quoted CSV field.');value+=c;}
    if(value.length>1024*1024 || row.length>100)throw new Error('CSV fields are limited to 1 MiB and tables to 100 columns.');
  }
  if(quoted)throw new Error('Unclosed quoted CSV field.');
  if(started || row.length){row.push(value);if(row.length>100)throw new Error('CSV tables are limited to 100 columns.');yield row;}
}
export function* logLines(text) {
  let start=0,line=0;
  while(start<text.length){let end=text.indexOf('\n',start);if(end<0)end=text.length;let content=text.slice(start,end);if(content.endsWith('\r'))content=content.slice(0,-1);yield {line:++line,text:content};start=end+1;}
}
export function logLevel(text) {const match=text.match(/\b(FATAL|CRITICAL|ERROR|WARNING|WARN|INFO|INFORMATION|DEBUG|TRACE)\b/i);return match?({FATAL:'Critical',CRITICAL:'Critical',ERROR:'Error',WARNING:'Warning',WARN:'Warning',INFO:'Information',INFORMATION:'Information',DEBUG:'Verbose',TRACE:'Verbose'}[match[1].toUpperCase()]):'';}
export function csvCell(value) {
  let text=String(value??'');
  if(/^\s*[=+\-@]/.test(text))text="'"+text;
  return '"'+text.replace(/"/g,'""')+'"';
}
