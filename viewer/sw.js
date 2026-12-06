// Opt-in offline application cache. Evidence files, queries and results are never cached.
const CACHE='d0xd-file-viewers-e84fa43eb0b2852c';
const ASSETS=['/viewer/','/viewer/index.html','/viewer/style.css','/viewer/app.mjs','/viewer/worker.mjs','/viewer/evtx.mjs','/viewer/text-readers.mjs','/viewer/data.mjs','/viewer/highlight.mjs','/viewer/README.md','/browser/style.css'];
self.addEventListener('install',event=>event.waitUntil(caches.open(CACHE).then(c=>c.addAll(ASSETS)).then(()=>self.skipWaiting())));
self.addEventListener('activate',event=>event.waitUntil(caches.keys().then(keys=>Promise.all(keys.filter(k=>k.startsWith('d0xd-file-viewers-')&&k!==CACHE).map(k=>caches.delete(k)))).then(()=>self.clients.claim())));
self.addEventListener('fetch',event=>{const u=new URL(event.request.url);if(event.request.method!=='GET'||u.origin!==self.location.origin||u.search||!ASSETS.includes(u.pathname))return;event.respondWith(fetch(event.request).then(response=>{if(response.ok){const copy=response.clone();event.waitUntil(caches.open(CACHE).then(c=>c.put(event.request,copy)));}return response;}).catch(()=>caches.match(event.request)));});
