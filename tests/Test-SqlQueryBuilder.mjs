import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {catalog,categories,defaults,buildSql,identifier,literal,parameter} from '../sql-query/engine.mjs';
const find=id=>catalog.find(q=>q.Id===id);
test('all 35 queries, categories, operational metadata and canonical SQL are preserved',async()=>{
 assert.equal(catalog.length,35);assert.equal(new Set(catalog.map(q=>q.Id)).size,35);assert.equal(categories.length,6);
 assert.equal(catalog.filter(q=>q.Type==='MODIFICATION').length,1);
 for(const q of catalog){
  assert.ok(categories.some(c=>c.Id===q.Category));assert.ok(q.Scope&&q.Permissions&&q.Compatibility&&q.Cost&&q.Description);
  assert.ok(['READ-ONLY','MODIFICATION'].includes(q.Type));
  const source=await readFile(new URL('../sql-query/sql/'+q.SqlFile,import.meta.url),'utf8');
  assert.equal(q.Sql,source.replaceAll('\r\n','\n'));
  const tokens=[...new Set([...q.Sql.matchAll(/\{\{([A-Za-z][A-Za-z0-9]*)\}\}/g)].map(m=>m[1]))].sort();
  assert.deepEqual(tokens,q.Parameters.map(p=>p.Name).sort());
 }
});
for(const q of catalog)test(q.Id+': default parameters generate complete SQL with original metadata',()=>{
 const result=buildSql(q.Id,defaults(q.Id));assert.ok(result.sql.trim());assert.ok(!result.sql.includes('{{'));assert.equal(result.snippet,q);
});
test('SQL identifiers and Unicode literals escape delimiters without treating them as code',()=>{
 assert.equal(identifier('a]b'),'[a]]b]');assert.equal(identifier('My DB'),'[My DB]');
 assert.equal(literal("O'Brien"),"N'O''Brien'");assert.equal(literal(null),'NULL');assert.equal(literal(''),"N''");
 assert.throws(()=>identifier(''));assert.throws(()=>identifier('x'.repeat(129)));assert.throws(()=>identifier('x\nGO'));
 assert.equal(parameter({Kind:'Literal'},'x'),"N'x'");
 const result=buildSql('fix-orphaned-users',{Database:'a]b; DROP DATABASE x;--',User:'u]1',Login:'{{User}}'});
 assert.ok(result.sql.includes('USE [a]]b; DROP DATABASE x;--]'));
 assert.ok(result.sql.includes('ALTER USER [u]]1]'));assert.ok(result.sql.includes('WITH LOGIN = [{{User}}]'));
 const check=buildSql('integrity-check',{Database:"a'); DROP DATABASE x;--"});
 assert.ok(check.sql.includes("N'a''); DROP DATABASE x;--'"));
});
test('integers use exact 64-bit arithmetic, reject injection and enforce bounds',()=>{
 const p={Kind:'Integer',Min:'1',Max:'10'};
 assert.equal(parameter(p,'0007'),'7');for(const value of ['0','11','7; DROP TABLE x','1.5','1e2','+2'])assert.throws(()=>parameter(p,value));
 assert.equal(parameter({Kind:'Integer'},'9223372036854775807'),'9223372036854775807');
 assert.throws(()=>parameter({Kind:'Integer'},'9223372036854775808'));
 assert.throws(()=>buildSql('oldest-active-transaction',{TopCount:'201'}));
 assert.throws(()=>buildSql('session-input-buffer',{SessionId:'51; KILL 51'}));
 assert.match(buildSql('long-running-queries',{ThresholdMinutes:'30'}).sql,/> 30 \* 60000/);
});
test('decimal arithmetic preserves precision and ranges; enums only allow declared options',()=>{
 const p={Kind:'Decimal',Min:'0',Max:'2'};
 assert.equal(parameter(p,'1.2500'),'1.25');assert.equal(parameter(p,'.5'),'0.5');
 assert.equal(parameter(p,'1.0000000000000000000000000001'),'1.0000000000000000000000000001');
 for(const value of ['1,25','-0.01','2.0000000000000000000000000001','1;SELECT 1','0.00000000000000000000000000001'])assert.throws(()=>parameter(p,value));
 assert.equal(parameter({Kind:'Decimal'},'-79228162514264337593543950335'),'-79228162514264337593543950335');
 assert.throws(()=>parameter({Kind:'Decimal'},'79228162514264337593543950336'));
 const e={Kind:'Enum',AllowedValues:['LIMITED','SAMPLED','DETAILED']};assert.equal(parameter(e,'sampled'),'SAMPLED');
 assert.throws(()=>parameter(e,'LIMITED; DROP TABLE x'));assert.throws(()=>parameter({Kind:'Unknown'},'x'));
});
test('diagnostic guards retain sleeping/internal transactions and distinguish submitted/active statements',()=>{
 const oldest=buildSql('oldest-active-transaction',{Database:'a]b',TopCount:'10'}).sql;
 assert.match(oldest,/USE \[a\]\]b\]/);assert.match(oldest,/TOP \(10\)/);
 assert.ok(oldest.includes('LEFT JOIN sys.dm_exec_sessions'));assert.ok(!/is_user_process\s*=/.test(oldest));
 const buffer=buildSql('session-input-buffer').sql;
 for(const field of ['LastSubmittedCommand','CurrentStatement','LEFT JOIN sys.dm_exec_requests'])assert.ok(buffer.includes(field));
 const reuse=buildSql('log-reuse-diagnostics');assert.ok(reuse.snippet.Compatibility.includes('2016 SP2'));
 for(const field of ['sys.dm_db_log_stats','sys.dm_db_log_space_usage','sys.dm_hadr_database_replica_states','database_transaction_log_bytes_used'])assert.ok(reuse.sql.includes(field));
 const blocking=buildSql('blocking-sessions').sql;assert.ok(!/JOIN\s+sys\.dm_exec_requests\s+AS\s+blocking/.test(blocking));assert.ok(blocking.includes('blocking_sess.open_transaction_count'));
 const tempdb=buildSql('tempdb-usage').sql;assert.match(tempdb,/alloc_page_count\s*-\s*user_objects_dealloc_page_count/);assert.ok(tempdb.includes('sys.dm_db_task_space_usage'));
 assert.match(buildSql('missing-indexes').sql,/avg_total_user_cost\s*\*\s*migs\.avg_user_impact\s*\*/);
 assert.ok(buildSql('compatibility-levels').sql.includes("WHEN 170 THEN 'SQL Server 2025'"));
});
test('defaults are independent and unknown templates fail closed',()=>{
 const a=defaults('fix-orphaned-users');a.Database='Changed';assert.equal(defaults('fix-orphaned-users').Database,'YourDatabase');
 assert.throws(()=>buildSql('unknown'));assert.throws(()=>defaults('unknown'));
});
test('homepage slots start with transfer, followed by sequential tools with SQL 9 and SentinelOne 10',async()=>{
 const html=await readFile(new URL('../index.html',import.meta.url),'utf8');
 const nav=html.split('<nav class="tool-nav"')[1].split('</nav>')[0];
 const links=[...nav.matchAll(/<a href="([^"]+)"[^>]*>.*?<b>(\d+)<\/b><\/a>/g)];
 assert.equal(links[0][1],'/transfer/');assert.equal(links[8][1],'/sql-query/');assert.equal(links[9][1],'/s1-query/');
 assert.deepEqual(links.map(m=>Number(m[2])),Array.from({length:links.length},(_,i)=>i+1));
 assert.ok(html.includes(`${links.length} TOOLS / CLIENT-SIDE`));
 const cli=await readFile(new URL('../win/Windows-Toolkit.ps1',import.meta.url),'utf8');
 assert.ok(!cli.includes('Start-PcSqlSnippetsMenu'));assert.ok(!cli.includes('BEGIN SQL SNIPPETS'));
});
