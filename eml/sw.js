// Opt-in application-only cache. No message content, attachment or report storage.
const CACHE='d0xd-eml-604a5090b3ffc663';
const ASSETS=['/eml/','/eml/index.html','/eml/app.mjs','/eml/parser.mjs','/eml/cfb.mjs','/eml/rtf.mjs','/eml/msg.mjs','/eml/reader.mjs','/eml/investigation.mjs','/eml/worker.mjs','/eml/style.css','/eml/README.md','/browser/style.css','/viewer/style.css'];
self.addEventListener('install',event=>event.waitUntil(caches.open(CACHE).then(c=>c.addAll(ASSETS)).then(()=>self.skipWaiting())));
self.addEventListener('activate',event=>event.waitUntil(caches.keys().then(keys=>Promise.all(keys.filter(k=>k.startsWith('d0xd-eml-')&&k!==CACHE).map(k=>caches.delete(k)))).then(()=>self.clients.claim())));
self.addEventListener('fetch',event=>{const u=new URL(event.request.url);if(event.request.method!=='GET'||u.origin!==self.location.origin||u.search||!ASSETS.includes(u.pathname))return;event.respondWith(fetch(event.request).then(response=>{if(response.ok){const copy=response.clone();event.waitUntil(caches.open(CACHE).then(c=>c.put(event.request,copy)));}return response;}).catch(()=>caches.match(event.request)));});
