const {chromium} = require('playwright');
const assert = require('node:assert/strict');
const {createServer} = require('node:http');
const fs = require('node:fs/promises');
const path = require('node:path');
(async()=>{
 const root=path.resolve(__dirname,'..');
 const server=createServer(async(req,res)=>{
  try {
   const url=new URL(req.url,'http://localhost');let pathname=decodeURIComponent(url.pathname);
   if(pathname.endsWith('/'))pathname+='index.html';
   const file=path.resolve(root,'.'+pathname);
   if(!file.startsWith(root+path.sep))throw Error('bad path');
   const body=await fs.readFile(file);
   const type={'.html':'text/html','.mjs':'text/javascript','.css':'text/css'}[path.extname(file)]||'application/octet-stream';
   res.writeHead(200,{'Content-Type':type});res.end(body);
  }catch{res.writeHead(404);res.end('Not found');}
 });
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 const base=`http://127.0.0.1:${server.address().port}`;
 let browser;
 try {
  browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH||'/usr/bin/chromium',args:['--no-sandbox']});
  const context=await browser.newContext({viewport:{width:1440,height:1000}});
  await context.addInitScript(()=>{
   window.__copied='';window.__denyCopy=false;
   Object.defineProperty(navigator,'clipboard',{value:{writeText:async text=>{if(window.__denyCopy)throw Error('denied');window.__copied=text;}}});
  });
  const page=await context.newPage(),errors=[],requests=[];
  page.on('pageerror',e=>errors.push(e.message));page.on('request',r=>requests.push({url:r.url(),method:r.method()}));
  await page.goto(base+'/s1-query/');
  await page.waitForFunction(()=>document.getElementById('query').value.includes('| group'));
  assert.equal(await page.locator('#preset option').count(),8);
  assert.match(await page.locator('#query').inputValue(),/events=count\(\)/);
  await page.locator('#copy').click();
  assert.equal(await page.evaluate(()=>window.__copied),await page.locator('#query').inputValue());
  await page.locator('#category').selectOption('Investigation templates');
  assert.equal(await page.locator('#preset option').count(),9);
  assert.equal(await page.locator('#copy').isDisabled(),true);
  assert.equal(await page.locator('#query').inputValue(),'');
  await page.locator('#parameter-Domain').fill('example.com');
  assert.match(await page.locator('#query').inputValue(),/event.dns.request = "example.com"/);
  await page.locator('#parameter-Match').selectOption('Contains');
  assert.match(await page.locator('#query').inputValue(),/event.dns.request contains "example.com"/);
  const hostile='x" OR true | union // <img src=x onerror=alert(1)>';
  await page.locator('#parameter-Domain').fill(hostile);
  assert.ok((await page.locator('#query').inputValue()).includes(JSON.stringify(hostile)));
  assert.equal(await page.locator('.builder img,.builder script').count(),0);
  await page.locator('#view').selectOption('events');
  assert.ok(!(await page.locator('#query').inputValue()).includes('\n| group'));
  await page.locator('summary').first().click();
  await page.locator('#scope').selectOption('names');
  await page.locator('#devices').fill('PC-01\nPC-02');
  assert.match(await page.locator('#query').inputValue(),/endpoint.name = "PC-01" OR endpoint.name = "PC-02"/);
  await page.locator('#devices').fill('');
  assert.equal(await page.locator('#query').inputValue(),'');
  assert.equal(await page.locator('#copy').isDisabled(),true);
  await page.locator('#reset').click();
  assert.equal(await page.locator('#scope').inputValue(),'none');
  assert.equal(await page.locator('#devices').inputValue(),'');
  assert.equal(await page.locator('#view').inputValue(),'summary');
  assert.equal(await page.locator('#category').inputValue(),'Everyday summaries');
  await page.evaluate(()=>window.__denyCopy=true);
  await page.locator('#copy').click();
  assert.match(await page.locator('#status').textContent(),/manual copying/);
  assert.equal(await page.locator('#query').evaluate(el=>el.selectionEnd-el.selectionStart), (await page.locator('#query').inputValue()).length);
  await page.locator('#preset').selectOption('iis-children');
  assert.match(await page.locator('#query').inputValue(),/src.process.name = "w3wp.exe"/);
  if(process.env.S1_QUERY_SCREENSHOT_DIR){await fs.mkdir(process.env.S1_QUERY_SCREENSHOT_DIR,{recursive:true});await page.screenshot({path:path.join(process.env.S1_QUERY_SCREENSHOT_DIR,'s1-query-desktop.png'),fullPage:true});}
  await page.setViewportSize({width:390,height:844});
  assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  if(process.env.S1_QUERY_SCREENSHOT_DIR)await page.screenshot({path:path.join(process.env.S1_QUERY_SCREENSHOT_DIR,'s1-query-mobile.png'),fullPage:true});
  assert.deepEqual(errors,[]);
  assert.ok(requests.every(r=>new URL(r.url).origin===base&&r.method==='GET'));
  assert.ok(!requests.some(r=>/\/sdl\/|\/web\/api\/|sentinelone\.net/.test(r.url)));
  assert.ok(!(await page.evaluate(()=>document.documentElement.outerHTML)).includes('type="password"'));
  const storage=await page.evaluate(()=>({local:localStorage.length,session:sessionStorage.length}));
  assert.deepEqual(storage,{local:0,session:0});
  console.log('PASS: live templates/parameters/views/scopes, copy/fallback, invalid-input clearing, DOM safety, reset, desktop/mobile layout; no API/external requests or persistence.');
 } finally {if(browser)await browser.close();await new Promise(resolve=>server.close(resolve));}
})().catch(e=>{console.error(e);process.exitCode=1;});
