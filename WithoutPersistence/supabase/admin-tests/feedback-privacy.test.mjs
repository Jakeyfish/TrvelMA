import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {pathToFileURL} from 'node:url';
const {PGlite}=await import(pathToFileURL(process.env.PGLITE_MODULE||new URL('./node_modules/@electric-sql/pglite/dist/index.js',import.meta.url).pathname));
const migration=await readFile(new URL('../migrations/202611110001_admin_backoffice.sql',import.meta.url),'utf8');
const ids={admin:'10000000-0000-4000-8000-000000000001',ordinary:'10000000-0000-4000-8000-000000000002',other:'10000000-0000-4000-8000-000000000003',session:'20000000-0000-4000-8000-000000000001',device:'30000000-0000-4000-8000-000000000001',request:'40000000-0000-4000-8000-000000000001'};
test('feedback privacy: owner deletion, bounded retention and private previews',async t=>{
 const db=new PGlite();
 t.after(()=>db.close());
 await db.exec(`create role anon;create role authenticated;create role service_role;create schema auth;
 create table auth.users(id uuid primary key,email text,created_at timestamptz default now());
 create table auth.sessions(id uuid primary key,user_id uuid,not_after timestamptz);
 create function auth.uid() returns uuid language sql stable as $$select (current_setting('request.jwt.claims',true)::jsonb->>'sub')::uuid$$;
 create function auth.jwt() returns jsonb language sql stable as $$select current_setting('request.jwt.claims',true)::jsonb$$;
 `);
 await db.exec(migration.split('create function public.admin_context')[0]+'commit;');
 const run=async name=>db.exec(await readFile(new URL('../migrations/'+name+'.sql',import.meta.url),'utf8'));
 await run('202611300001_customer_feedback');
 const scalar=async (expr,args=[])=>(await db.query('select '+expr+' as value',args)).rows[0].value;
 const login=async id=>{
   await db.exec(id?'set role authenticated':'set role anon');
   await db.query("select set_config('request.jwt.claims',$1,false)",[JSON.stringify({sub:id})]);
 };
 const remove=(id,key=null)=>scalar('delete_own_feedback($1,$2)',[id,key]);
 await db.exec(`insert into auth.users(id) values ('${ids.ordinary}'),('${ids.other}');
 insert into admin_private.feedback(id,receipt,body,category,device)
 values ('${ids.device}',sha256(uuid_send('${ids.request}'::uuid)),'guest','bug','test');
 insert into admin_private.feedback(id,owner_id,body,category,device)
 values ('${ids.session}','${ids.ordinary}','account','idea','test');
 insert into admin_private.feedback_queue(ticket) values ('${ids.device}'),('${ids.session}');`);
 await run('202612210001_feedback_privacy');
 assert.equal(await scalar('(select count(*)::int from admin_private.feedback)'),2);
 for(const role of ['anon','authenticated','service_role']){
  await db.exec('set role '+role);
  await assert.rejects(scalar('admin_private.feedback_retention(true)'),/permission/);
 }
 await login(null);
 await assert.rejects(remove(ids.device),/IDENTITY/);
 assert.equal(await remove(ids.device,ids.other),false);
 assert.equal(await remove(ids.session,ids.request),false);
 await login(ids.other);
 assert.equal(await remove(ids.session),false);
 await assert.rejects(remove(ids.device,ids.request),/IDENTITY/);
 await login(ids.ordinary);
 assert.equal(await remove(ids.session),true);
 assert.equal(await remove(ids.session),false);
 await login(null);
 assert.equal(await remove(ids.device,ids.request),true);
 assert.deepEqual(await scalar('customer_feedback($1)',[ids.request]),[]);
 await db.exec('reset role');
 assert.equal(await scalar('(select count(*)::int from admin_private.feedback_queue)'),0);
 await db.exec(`insert into admin_private.feedback(id,receipt,category,body,status,device,photo,created,updated)
 select gen_random_uuid(),sha256(uuid_send(gen_random_uuid())),'idea',label,s,'phone',decode('ffd8ff0000000000ffd9','hex'),
 now()-age*interval '1 day', now()-last_change*interval '1 day'
 from (values ('recent','open',29,29),('strip','open',30,30),('keep','resolved',120,89),
 ('expired','resolved',120,90),('reopened','processing',120,91),('maximum','open',180,1)) v(label,s,age,last_change);
 insert into admin_private.audit(actor,app_id,action,occurred_at) values
 ('${ids.admin}','trvelma-production','feedback_update',now()-interval '180 days'),
 ('${ids.admin}','trvelma-production','other',now()-interval '200 days');
 insert into admin_private.feedback_limits values (decode('aa','hex'),now()-interval '2 hours',1);`);
 const counts={tickets:2,attachments_or_device:3,rate_buckets:1,audit:1};
 assert.deepEqual(await scalar('admin_private.feedback_retention()'),{...counts,applied:false});
 assert.deepEqual(await scalar('admin_private.feedback_retention(null)'),{...counts,applied:false});
 assert.deepEqual(await scalar('admin_private.feedback_retention(true)'),{...counts,applied:true});
 assert.deepEqual((await db.query("select body from admin_private.feedback order by body")).rows.map(x=>x.body),['keep','recent','reopened','strip']);
 assert.equal(await scalar("(select count(*)::int from admin_private.feedback where body<>'recent' and (photo is not null or device<>''))"),0);
 assert.equal(await scalar("(select count(*)::int from admin_private.feedback where body='recent' and photo is not null and device='phone')"),1);
 assert.equal(await scalar("(select action from admin_private.audit)"),'other');
 assert.deepEqual(await scalar('admin_private.feedback_retention(true)'),{tickets:0,attachments_or_device:0,rate_buckets:0,audit:0,applied:true});
});
