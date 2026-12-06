// Optional real-browser checks; serve the repo, then run with Playwright/Chromium.
const {chromium}=require('playwright');
const assert=require('node:assert/strict');
const fs=require('node:fs/promises');
const path=require('node:path');
(async()=>{
 const base=process.env.BROWSER_TEST_URL||'http://127.0.0.1:8765';
 const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH||'/usr/bin/chromium',args:['--no-sandbox']});
 try{
  const context=await browser.newContext({viewport:{width:1440,height:1000},acceptDownloads:true});const page=await context.newPage();const errors=[],external=[],writes=[];
  page.on('pageerror',e=>errors.push(e.message));page.on('request',r=>{if(new URL(r.url()).origin!==new URL(base).origin)external.push(r.url());if(r.method()!=='GET')writes.push(r.method());});
  await page.goto(base+'/viewer/#evtx');
  const fixture=path.join(__dirname,'fixtures/evtx/security.evtx');
  await page.locator('#files').setInputFiles(fixture);await page.locator('#open').click();
  await page.waitForFunction(()=>document.getElementById('status').textContent.startsWith('7 records loaded'));
  assert.equal(await page.locator('#rows tr').count(),7);assert.equal(await page.locator('#warnings').isVisible(),false);
  await page.locator('#event-id').fill('5152');await page.locator('#filters button[type=submit]').click();await page.waitForFunction(()=>document.getElementById('result-count').textContent.startsWith('2 matching'));
  await page.locator('#rows button').first().click();await page.waitForFunction(()=>document.getElementById('detail').textContent.includes('<Event'));
  assert.equal(await page.locator('#detail').evaluate(e=>new DOMParser().parseFromString(e.textContent,'application/xml').querySelector('parsererror')===null),true);
  await page.screenshot({path:'/tmp/evtx-viewer-desktop.png',fullPage:true});
  await context.grantPermissions(['clipboard-read','clipboard-write']);await page.locator('#copy-detail').click();assert.match(await page.evaluate(()=>navigator.clipboard.readText()),/<Event/);
  const [json]=await Promise.all([page.waitForEvent('download'),page.locator('#export-json').click()]);const records=JSON.parse(await fs.readFile(await json.path(),'utf8'));assert.equal(records.length,2);assert.equal(records[0].eventId,'5152');
  await page.locator('#files').setInputFiles([fixture,path.join(__dirname,'fixtures/evtx/system.evtx')]);await page.locator('#open').click();await page.waitForFunction(()=>document.getElementById('status').textContent.startsWith('115 records loaded'));
  assert.equal(await page.locator('#rows tr').count(),100);await page.locator('#next').click();await page.waitForFunction(()=>document.getElementById('page').textContent==='Page 2 / 2');assert.equal(await page.locator('#rows tr').count(),15);
  await page.locator('#source').selectOption('0');await page.locator('#filters button[type=submit]').click();await page.waitForFunction(()=>document.getElementById('result-count').textContent.startsWith('7 matching'));
  await page.locator('#source').selectOption('');await page.locator('#from').fill('2020-01-01T00:00');await page.locator('#filters button[type=submit]').click();await page.waitForFunction(()=>document.getElementById('result-count').textContent.startsWith('0 matching'));
  await page.locator('#clear').click();assert.equal(await page.locator('#rows tr').count(),0);assert.equal(await page.locator('#source option').count(),1);assert.equal(await page.locator('#columns th').count(),0);
  // Inert arbitrary file content, malformed input, and explicit warnings.
  await page.locator('#files').setInputFiles({name:'invalid.evtx',mimeType:'application/octet-stream',buffer:Buffer.from('<img src=x onerror=alert(1)>')});await page.locator('#open').click();await page.waitForFunction(()=>document.getElementById('status').textContent.includes('PARTIAL RESULTS'));assert.equal(await page.locator('#warnings').isVisible(),true);assert.equal(await page.locator('img').count(),0);
  await page.locator('[data-mode=csv]').click();
  const csv='User,User,Note\r\n"Alice, Inc.","a""b","one\r\ntwo"\r\nBob,=1+1,"<img src=x onerror=alert(1)>"\r\n';
  await page.locator('#files').setInputFiles({name:'data.csv',mimeType:'text/csv',buffer:Buffer.from(csv)});await page.locator('#open').click();await page.waitForFunction(()=>document.getElementById('status').textContent.startsWith('2 records loaded')).catch(async e=>{throw new Error(e.message+' · '+await page.locator('#status').innerText()+' · '+await page.locator('#warning-list').innerText());});
  assert.equal(await page.locator('#rows tr').count(),2);assert.equal(await page.locator('img').count(),0);await page.locator('#columns button').first().click();await page.waitForFunction(()=>document.querySelector('#columns button').textContent.includes('↑'));
  await page.locator('#search').fill('Bob');await page.locator('#filters button[type=submit]').click();await page.waitForFunction(()=>document.getElementById('result-count').textContent.startsWith('1 matching'));
  const [csvExport]=await Promise.all([page.waitForEvent('download'),page.locator('#export-csv').click()]);const exported=await fs.readFile(await csvExport.path(),'utf8');assert.match(exported,/'=1\+1/);assert.doesNotMatch(exported,/Alice/);
  await page.locator('#rows button').first().click();await page.waitForFunction(()=>document.getElementById('detail').textContent.includes('=1+1'));assert.match(await page.locator('#detail').innerText(),/"User",\s*"User"/);
  await page.locator('[data-mode=logs]').click();await page.locator('#files').setInputFiles({name:'client.log',mimeType:'text/plain',buffer:Buffer.from('2026-12-06T09:00:00Z INFO started\n2026-12-06T09:01:00Z ERROR connection failed\n2026-12-06T09:02:00Z WARN retry\n')});await page.locator('#open').click();await page.waitForFunction(()=>document.getElementById('status').textContent.startsWith('3 records loaded'));
  assert.equal(await page.locator('#rows tr[data-level=Error]').count(),1);await page.locator('#level').selectOption('Error');await page.locator('#filters button[type=submit]').click();await page.waitForFunction(()=>document.getElementById('result-count').textContent.startsWith('1 matching'));await page.locator('#rows button').first().click();await page.waitForFunction(()=>document.getElementById('detail').textContent.includes('Nearby lines'));assert.match(await page.locator('#detail').innerText(),/INFO started/);
  await page.screenshot({path:'/tmp/file-viewers-desktop.png',fullPage:true});await page.setViewportSize({width:390,height:844});assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);await page.screenshot({path:'/tmp/file-viewers-mobile.png',fullPage:true});await page.setViewportSize({width:320,height:700});assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
  assert.equal(await page.evaluate(()=>localStorage.length),0);
  await page.locator('#offline').click();await page.waitForFunction(()=>document.getElementById('offline-status').textContent.startsWith('Ready for offline use'),null,{timeout:30000});
  assert.equal(await page.evaluate(async()=>{for(const key of await caches.keys())for(const r of await(await caches.open(key)).keys())if(!['/viewer/','/viewer/index.html','/viewer/style.css','/viewer/app.mjs','/viewer/worker.mjs','/viewer/evtx.mjs','/viewer/data.mjs','/viewer/text-readers.mjs','/viewer/README.md','/browser/style.css'].includes(new URL(r.url).pathname))return false;return true;}),true);
  await context.setOffline(true);await page.reload();await page.locator('[data-mode=evtx]').click();await page.locator('#files').setInputFiles(fixture);await page.locator('#open').click();await page.waitForFunction(()=>document.getElementById('status').textContent.startsWith('7 records loaded'));await context.setOffline(false);
  assert.deepEqual(errors,[]);assert.deepEqual(external,[]);assert.deepEqual(writes,[]);
  // A deliberately nonresponsive worker makes cancellation deterministic.
  const cancel=await context.newPage();await cancel.addInitScript(()=>{window.stops=0;window.Worker=class{postMessage(){}terminate(){window.stops++;}};});await cancel.goto(base+'/viewer/#logs');await cancel.locator('#files').setInputFiles({name:'wait.log',mimeType:'text/plain',buffer:Buffer.from('waiting')});await cancel.locator('#open').click();await cancel.locator('#cancel').click();assert.match(await cancel.locator('#status').innerText(),/Operation canceled/);assert.equal(await cancel.evaluate(()=>stops),1);assert.equal(await cancel.locator('#workbench').isVisible(),false);
  console.log('PASS: Independent EVTX parsing, multi-file timeline, filters/XML, full exports, CSV quoting/sorting, log context, inert content, clear/cancel, mobile layout and offline reopening. No external requests or evidence storage.');
 }finally{await browser.close();}
})().catch(error=>{console.error(error);process.exitCode=1;});
