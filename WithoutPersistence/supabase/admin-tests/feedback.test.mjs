import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {pathToFileURL} from 'node:url';
const {PGlite}=await import(pathToFileURL(process.env.PGLITE_MODULE||new URL('./node_modules/@electric-sql/pglite/dist/index.js',import.meta.url).pathname));
const migration=await readFile(new URL('../migrations/202611110001_admin_backoffice.sql',import.meta.url),'utf8');
const ids={admin:'10000000-0000-4000-8000-000000000001',ordinary:'10000000-0000-4000-8000-000000000002',other:'10000000-0000-4000-8000-000000000003',session:'20000000-0000-4000-8000-000000000001',device:'30000000-0000-4000-8000-000000000001',request:'40000000-0000-4000-8000-000000000001'};
let db;
async function claims(user=ids.admin,aal='aal2',recent=true){await db.query(`select set_config('request.jwt.claims',$1,false)`,[JSON.stringify({sub:user,aal,session_id:ids.session,amr:[{method:'totp',timestamp:Math.floor(Date.now()/1000)-(recent?0:3600)}]})]);}
async function denied(sql,args=[],pattern=/ADMIN_/){await assert.rejects(()=>db.query(sql,args),pattern);}
import {deliver} from '../functions/feedback-push/deliver.mjs';
test('feedback delivery is generic, scoped and retryable',async()=>{
 for(const sandbox of [false,true]){
  for(const [status,expected] of [[200,'sent'],[410,'invalid'],[503,'retry']]){
   assert.equal(await deliver({sandbox,token:'abc',body:'private'},'stub',async(url,opts)=>{
    assert.equal(url.includes('sandbox'),sandbox);
    assert.equal(opts.headers['apns-topic'],'com.yunshengtech.appmanagement');
    assert.ok(!opts.body.includes('private'));
    return new Response('',{status});
   }),expected);
  }
 }
});
test('private receipt, account isolation, MFA, reply, queue and idempotency',async t=>{
 db=new PGlite();
 await db.exec(`create role anon;create role authenticated;create role service_role;create schema auth;
 create table auth.users(id uuid primary key,email text,created_at timestamptz default now());
 create table auth.sessions(id uuid primary key,user_id uuid,not_after timestamptz);
 create function auth.uid() returns uuid language sql stable as $$select (current_setting('request.jwt.claims',true)::jsonb->>'sub')::uuid$$;
 create function auth.jwt() returns jsonb language sql stable as $$select current_setting('request.jwt.claims',true)::jsonb$$;
 `);
 t.after(()=>db.close());
 await db.exec(migration.split('create function public.admin_context')[0]+'commit;');
 await db.exec(await readFile(new URL('../migrations/202611300001_customer_feedback.sql',import.meta.url),'utf8'));
 await db.exec(`insert into auth.users(id) values ('${ids.admin}'),('${ids.ordinary}'),('${ids.other}');
 insert into auth.sessions values ('${ids.session}','${ids.admin}',null);
 insert into admin_private.principals values ('${ids.admin}',true);
 insert into admin_private.bindings values ('${ids.admin}','trvelma-production','write');set role authenticated;`);
 const query=async sql=>(await db.query('select '+sql+' as result')).rows[0].result;
 const app="'trvelma-production'";
 await claims();
 await query(`admin_feedback_device(${app},repeat('a',64),true)`);
 await db.exec("set role anon;set request.jwt.claims='{}'");
 const submit=`customer_feedback('${ids.request}','${ids.device}','idea','private','ios','/9j/AAAAAAAB/9k=')`;
 await denied(`select admin_feedback(${app})`,[],/permission/);
 await denied("select feedback_delivery()",[],/permission/);
 await denied("select * from admin_private.feedback",[],/permission/);
 await assert.rejects(query("customer_feedback()"));
 await assert.rejects(query(`customer_feedback('${ids.other}','${ids.device}','bug','test','','AAAA')`));
 assert.equal((await query(submit)).length,1);
 assert.equal((await query(submit)).length,1);
 assert.deepEqual(await query(`customer_feedback('${ids.other}')`),[]);
 await db.exec("set role authenticated");
 await claims(ids.ordinary);
 assert.equal((await query(`customer_feedback(null,'${ids.ordinary}','bug','hello')`)).length,1);
 await assert.rejects(query(`customer_feedback('${ids.request}')`));
 await claims(ids.other);
 assert.deepEqual(await query("customer_feedback()"),[]);
 await claims(ids.admin,'aal1');
 await assert.rejects(query(`admin_feedback(${app})`),/MFA/);
 await claims(ids.admin,'aal2',false);
 const update=`admin_feedback(${app},'resolved',0,'${ids.device}',0,'bug','answer')`;
 await assert.rejects(query(update),/RECENT/);
 await claims();
 assert.equal((await query(`admin_feedback(${app})`)).length,2);
 assert.equal((await query(update))[0].photo,'/9j/AAAAAAAB/9k=');
 await assert.rejects(query(update),/STALE/);
 await db.exec("reset role; update admin_private.bindings set permission='read';set role authenticated");
 await assert.rejects(query(update),/FORBIDDEN/);
 await db.exec("set role anon;set request.jwt.claims='{}'");
 const [row]=await query(`customer_feedback('${ids.request}')`);
 assert.equal(row.replies[0].body,'answer');
 assert.equal(row.status,'resolved');
 assert.ok(!row.photo && !row.receipt);
 await db.exec("set role service_role");
 const jobs=await query("feedback_delivery()");
 assert.equal(jobs.length,2);
 assert.deepEqual(await query("feedback_delivery()"),[]);
 await query(`feedback_delivery('${jobs[0].id}',true)`);
 await db.exec("reset role");
 assert.equal(await query("(select count(*)::int from admin_private.feedback_devices)"),0);
 assert.equal(await query("(select count(*)::int from admin_private.audit where action='feedback_update')"),1);
 await db.exec("set role authenticated");
 await t.test('disabling one device drops only its pending notifications and re-enabling does not replay them',async()=>{
  await claims();
  const register=(letter,enabled)=>query(`admin_feedback_device(${app},repeat('${letter}',64),${enabled?'true':'null'})`);
  await register('a',true);
  await register('b',true);
  const feedback=async()=>{
   await claims(ids.ordinary);
   await query("customer_feedback(null,gen_random_uuid(),'other','notification check')");
   await claims();
  };
  await feedback();
  await register('a',false);
  await feedback();
  await register('a',true);
  await feedback();
  await db.exec('set role service_role');
  const deliveries=await query('feedback_delivery()');
  assert.deepEqual(deliveries.map(job=>job.token[0]).sort(),['a','b','b','b']);
  await db.exec('set role authenticated');
 });
 await claims(ids.other);
 for(let i=0;i<10;i++)await query("customer_feedback(null,gen_random_uuid(),'bug','test')");
 await assert.rejects(query("customer_feedback(null,gen_random_uuid(),'bug','limit')"),/FEEDBACK_LIMIT/);
 await db.exec(`reset role;delete from auth.users where id='${ids.other}'`);
 assert.equal(await query(`(select count(*)::int from admin_private.feedback where owner_id='${ids.other}')`),0);
});
