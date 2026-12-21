begin;
create table admin_private.feedback (
 id uuid primary key, owner_id uuid references auth.users on delete cascade, receipt bytea unique,
 category text not null check(category in ('bug','account','billing','idea','other')),
 body text not null check(length(body) between 1 and 2000 and body ~ '[^[:space:]]'),
 device text not null check(length(device)<=180), photo bytea,
 status text not null default 'open' check(status in ('open','processing','resolved')),
 replies jsonb not null default '[]', revision int not null default 0,
 created timestamptz not null default now(), updated timestamptz not null default now(),
 check ((owner_id is null) <> (receipt is null)),
 check(photo is null or (length(photo) between 10 and 450000 and
 substring(photo from 1 for 3)=decode('ffd8ff','hex') and substring(photo from length(photo)-1)=decode('ffd9','hex')))
);
create index on admin_private.feedback(owner_id,created desc);
create index on admin_private.feedback(created desc);
create table admin_private.feedback_limits(bucket bytea primary key, since timestamptz not null, hits int not null);
create table admin_private.feedback_devices(
 token text primary key check(token ~ '^[a-f0-9]{64,200}$'), actor uuid not null references admin_private.principals on delete cascade,
 sandbox boolean not null, registered timestamptz not null default now());
create table admin_private.feedback_queue(
 id uuid primary key default gen_random_uuid(), ticket uuid not null references admin_private.feedback on delete cascade,
 token text references admin_private.feedback_devices on delete cascade, attempts int not null default 0, due timestamptz default now());
alter table admin_private.feedback enable row level security;
alter table admin_private.feedback_limits enable row level security;
alter table admin_private.feedback_devices enable row level security;
alter table admin_private.feedback_queue enable row level security;
revoke all on admin_private.feedback,admin_private.feedback_devices,admin_private.feedback_limits,admin_private.feedback_queue from public,anon,authenticated;

create function public.customer_feedback(p_receipt uuid default null,p_id uuid default null,p_category text default null,
 p_body text default null,p_device text default '',p_photo text default null,p_offset int default 0)
returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); r bytea:=sha256(uuid_send(p_receipt)); n int; k bytea;
begin
 if (u is null)=(r is null) then raise exception 'FEEDBACK_IDENTITY'; end if;
 if p_id is not null then
  if length(p_photo)>600000 then raise exception 'FEEDBACK_SIZE'; end if;
  k:=sha256(convert_to(coalesce(u::text,nullif(current_setting('request.headers',true),'')::jsonb->>'cf-connecting-ip',
   split_part(nullif(current_setting('request.headers',true),'')::jsonb->>'x-forwarded-for',',',1),'anonymous')||date_trunc('hour',now())::text,'utf8'));
  delete from admin_private.feedback_limits where since<now()-interval '2 hours';
  insert into admin_private.feedback_limits as l values(k,now(),1) on conflict(bucket) do update set hits=l.hits+1 returning hits into n;
  if n>10 then raise exception 'FEEDBACK_LIMIT'; end if;
  insert into admin_private.feedback(id,owner_id,receipt,category,body,device,photo)
  values(p_id,u,r,p_category,btrim(p_body),p_device,decode(p_photo,'base64')) on conflict(id) do nothing;
  if found then
   insert into admin_private.feedback_queue(ticket,token) select p_id,token from admin_private.feedback_devices;
  elsif not exists(select from admin_private.feedback where id=p_id and owner_id is not distinct from u and receipt is not distinct from r
    and body=btrim(p_body) and category=p_category and photo is not distinct from decode(p_photo,'base64')) then raise exception 'FEEDBACK_CONFLICT'; end if;
 end if;
 return (select coalesce(jsonb_agg(t),'[]') from (select id,category,body,status,replies,created,updated,photo is not null as attached
 from admin_private.feedback where owner_id=u or receipt=r order by created desc,id limit 25 offset greatest(p_offset,0)) t);
end $$;

create function public.admin_feedback(p_app text,p_status text default null,p_offset int default 0,p_id uuid default null,
 p_revision int default null,p_category text default null,p_reply text default '') returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor_id uuid:=admin_private.authorize(p_app,p_revision is not null);
begin
 if p_app<>'trvelma-production' then raise exception 'ADMIN_APP_FORBIDDEN'; end if;
 if p_revision is not null then
  if length(p_reply)>2000 then raise exception 'FEEDBACK_SIZE'; end if;
  update admin_private.feedback set status=p_status,category=p_category,updated=now(),revision=revision+1,
   replies=case when btrim(p_reply)<>'' then replies||jsonb_build_array(jsonb_build_object('body',btrim(p_reply),'created',now())) else replies end
  where id=p_id and revision=p_revision;
  if not found then raise exception 'FEEDBACK_STALE'; end if;
  insert into admin_private.audit(actor,app_id,target,action,after_value) values(actor_id,p_app,p_id,'feedback_update',
   jsonb_build_object('status',p_status,'category',p_category,'revision',p_revision+1));
 end if;
 return (select coalesce(jsonb_agg(t),'[]') from (select id,category,body,status,replies,created,updated,revision,device,
   photo is not null as attached,case when p_id is not null then replace(encode(photo,'base64'),chr(10),'') end as photo
   from admin_private.feedback where case when p_id is not null then id=p_id else p_status is null or status=p_status end
   order by created desc,id limit 25 offset greatest(p_offset,0)) t);
end $$;

create function public.admin_feedback_device(p_app text,p_token text,p_sandbox boolean default null)
returns boolean language plpgsql security definer set search_path='' as $$
declare a uuid:=admin_private.authorize(p_app);
begin
 if p_app<>'trvelma-production' then raise exception 'ADMIN_APP_FORBIDDEN'; end if;
 delete from admin_private.feedback_devices where token=p_token and (actor=a or p_sandbox is not null);
 if p_sandbox is not null then insert into admin_private.feedback_devices(token,actor,sandbox) values(p_token,a,p_sandbox); end if;
 return true;
end $$;

create function public.feedback_delivery(p_done uuid default null,p_invalid boolean default false)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb; begin
 if p_done is not null then
  if p_invalid then delete from admin_private.feedback_devices where token=(select token from admin_private.feedback_queue where id=p_done); end if;
  delete from admin_private.feedback_queue where id=p_done;
  return '[]';
 end if;
 delete from admin_private.feedback_queue where attempts>=5 and due<now() or not exists(
 select from admin_private.feedback_devices d join admin_private.principals p on p.user_id=d.actor
 join admin_private.bindings b on b.user_id=p.user_id join admin_private.applications a on a.id=b.app_id
 where d.token=feedback_queue.token and p.enabled and a.enabled and a.id='trvelma-production' and a.backend='local');
 with batch as (select id from admin_private.feedback_queue where due<=now() order by due limit 20 for update skip locked),
 jobs as (update admin_private.feedback_queue q set attempts=attempts+1,due=now()+interval '2 minutes'*(attempts+1)
 from batch where q.id=batch.id returning q.id,q.token)
 select coalesce(jsonb_agg(jsonb_build_object('id',j.id,'token',j.token,'sandbox',d.sandbox)),'[]')
 into result from jobs j join admin_private.feedback_devices d using(token); return result;
end $$;
revoke all on function public.customer_feedback,public.admin_feedback,public.admin_feedback_device,public.feedback_delivery from public,anon,authenticated;
grant execute on function public.customer_feedback to anon,authenticated;
grant execute on function public.admin_feedback,public.admin_feedback_device to authenticated;
grant execute on function public.feedback_delivery to service_role;
commit;
