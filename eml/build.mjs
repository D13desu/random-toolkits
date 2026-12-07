import {readFile,writeFile} from 'node:fs/promises';import {createHash} from 'node:crypto';
const root=new URL('./',import.meta.url),hash=createHash('sha256');
for(const name of ['index.html','app.mjs','parser.mjs','cfb.mjs','rtf.mjs','msg.mjs','reader.mjs','investigation.mjs','worker.mjs','style.css','README.md','../browser/style.css','../viewer/style.css'])hash.update(await readFile(new URL(name,root)));
const path=new URL('sw.js',root),source=await readFile(path,'utf8');await writeFile(path,source.replace(/const CACHE='[^']+';/,`const CACHE='d0xd-eml-${hash.digest('hex').slice(0,16)}';`));console.log('Versioned the offline EML application cache.');
