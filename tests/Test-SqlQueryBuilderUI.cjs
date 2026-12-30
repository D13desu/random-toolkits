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
  await page.goto(base+'/');
  const links=page.locator('.tool-nav a');
  assert.equal(await links.first().getAttribute('href'),'/transfer/');
  assert.equal(await links.nth(8).getAttribute('href'),'/sql-query/');
  assert.equal(await links.nth(9).getAttribute('href'),'/s1-query/');
  await links.nth(8).click();
  await page.waitForFunction(()=>document.getElementById('query').value.includes('USE [YourDatabase]'));
  assert.equal(await page.locator('#category option').count(),6);
  assert.equal(await page.locator('#modification').isVisible(),false);
  await page.locator('#preset').selectOption('fix-orphaned-users');
  assert.equal(await page.locator('#modification').isVisible(),true);
  assert.equal(await page.locator('#type').textContent(),'MODIFICATION');
  assert.ok((await page.locator('#permissions').textContent()).length>0);
  await page.locator('#parameter-Database').fill('db]name');
  await page.locator('#parameter-User').fill('u]name');
  await page.locator('#parameter-Login').fill('{{User}}');
  let sql=await page.locator('#query').inputValue();
  assert.ok(sql.includes('USE [db]]name]'));assert.ok(sql.includes('ALTER USER [u]]name]'));assert.ok(sql.includes('WITH LOGIN = [{{User}}]'));
  await page.locator('#copy').click();assert.equal(await page.evaluate(()=>window.__copied),sql);
  await page.locator('#parameter-User').fill('<img src=x onerror=alert(1)>');
  assert.equal(await page.locator('.builder img,.builder script').count(),0);
  await page.locator('#category').selectOption('health');
  await page.locator('#preset').selectOption('integrity-check');
  assert.equal(await page.locator('#type').textContent(),'READ-ONLY');
  assert.equal(await page.locator('#modification').isVisible(),false);
  assert.equal(await page.locator('#cost').textContent(),'Heavy');
  await page.locator('#parameter-Database').fill("O'Brien");
  assert.ok((await page.locator('#query').inputValue()).includes("N'O''Brien'"));
  await page.locator('#category').selectOption('connections');
  await page.locator('#preset').selectOption('oldest-active-transaction');
  await page.locator('#parameter-TopCount').fill('201');
  assert.equal(await page.locator('#copy').isDisabled(),true);assert.equal(await page.locator('#query').inputValue(),'');
  assert.match(await page.locator('#error').textContent(),/200/);
  await page.locator('#parameter-TopCount').fill('10');
  assert.equal(await page.locator('#copy').isDisabled(),false);assert.ok((await page.locator('#query').inputValue()).includes('TOP (10)'));
  await page.locator('#preset').selectOption('session-input-buffer');
  await page.locator('#parameter-SessionId').fill('51; KILL 51');assert.equal(await page.locator('#copy').isDisabled(),true);
  await page.locator('#parameter-SessionId').fill('51');assert.equal(await page.locator('#copy').isDisabled(),false);
  await page.locator('#reset').click();
  assert.equal(await page.locator('#category').inputValue(),'users');
  assert.equal(await page.locator('#parameter-Database').inputValue(),'YourDatabase');
  await page.evaluate(()=>window.__denyCopy=true);await page.locator('#copy').click();
  assert.match(await page.locator('#status').textContent(),/manual copying/);
  assert.equal(await page.locator('#query').evaluate(el=>el.selectionEnd-el.selectionStart),(await page.locator('#query').inputValue()).length);
  if(process.env.SQL_QUERY_SCREENSHOT_DIR){await fs.mkdir(process.env.SQL_QUERY_SCREENSHOT_DIR,{recursive:true});await page.screenshot({path:path.join(process.env.SQL_QUERY_SCREENSHOT_DIR,'sql-query-desktop.png'),fullPage:true});}
  await page.setViewportSize({width:390,height:844});
  assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  if(process.env.SQL_QUERY_SCREENSHOT_DIR)await page.screenshot({path:path.join(process.env.SQL_QUERY_SCREENSHOT_DIR,'sql-query-mobile.png'),fullPage:true});
  assert.deepEqual(errors,[]);
  assert.ok(requests.every(r=>new URL(r.url).origin===base&&r.method==='GET'));
  assert.deepEqual(await page.evaluate(()=>({local:localStorage.length,session:sessionStorage.length})),{local:0,session:0});
  console.log('PASS: homepage transfer slot 1 and query slots 9/10, six categories, parameter escaping, modification warning/metadata, numeric rejection, live preview, copy/fallback, DOM safety, reset and desktop/mobile layout; no external calls or storage.');
 } finally {if(browser)await browser.close();await new Promise(resolve=>server.close(resolve));}
})().catch(e=>{console.error(e);process.exitCode=1;});
