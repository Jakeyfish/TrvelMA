-- Installing this migration never schedules a job or deletes existing records.
begin;
create index feedback_resolved_age on admin_private.feedback(updated) where status='resolved';
create index feedback_audit_age on admin_private.audit(occurred_at) where action='feedback_update';
create index feedback_queue_ticket on admin_private.feedback_queue(ticket);
create index feedback_limits_age on admin_private.feedback_limits(since);

-- The caller must supply both the ticket id and the same identity used to read it.
-- No caller-controlled owner id, no distinguishing unknown from unauthorized ids.
create function public.delete_own_feedback(p_id uuid,p_receipt uuid default null)
returns boolean language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid();
begin
 if (u is null)=(p_receipt is null) or p_id is null then
  raise exception 'FEEDBACK_IDENTITY' using errcode='42501';
 end if;
 delete from admin_private.feedback where id=p_id and
   ((u is not null and owner_id=u) or
    (u is null and owner_id is null and receipt=sha256(uuid_send(p_receipt))));
 return found;
end $$;
revoke all on function public.delete_own_feedback(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.delete_own_feedback(uuid,uuid) to anon,authenticated;

-- Private, owner-only. Default and NULL are previews. Counts never include ticket content.
create function admin_private.feedback_retention(p_apply boolean default false)
returns jsonb language plpgsql security invoker set search_path='' set timezone='UTC' as $$
declare
 cutoff timestamptz:=statement_timestamp();
 n_tickets bigint; n_media bigint; n_limits bigint; n_audit bigint;
begin
 if p_apply is true then
  delete from admin_private.feedback where created<=cutoff-interval '180 days'
    or (status='resolved' and updated<=cutoff-interval '90 days');
  get diagnostics n_tickets = row_count;
  -- Do not change updated/revision: stripping a screenshot must not extend the ticket lifetime.
  update admin_private.feedback set photo=null,device=''
    where created<=cutoff-interval '30 days' and (photo is not null or device<>'');
  get diagnostics n_media = row_count;
  delete from admin_private.feedback_limits where since<=cutoff-interval '2 hours';
  get diagnostics n_limits = row_count;
  delete from admin_private.audit where action='feedback_update' and app_id='trvelma-production'
    and occurred_at<=cutoff-interval '180 days';
  get diagnostics n_audit = row_count;
 else
  with due as (
   select created<=cutoff-interval '180 days' or (status='resolved' and updated<=cutoff-interval '90 days') as expired,
     created<=cutoff-interval '30 days' and (photo is not null or device<>'') as strip
   from admin_private.feedback
  ) select count(*) filter(where expired),count(*) filter(where not expired and strip)
    into n_tickets,n_media from due;
  select count(*) into n_limits from admin_private.feedback_limits where since<=cutoff-interval '2 hours';
  select count(*) into n_audit from admin_private.audit where action='feedback_update'
    and app_id='trvelma-production' and occurred_at<=cutoff-interval '180 days';
 end if;
 return jsonb_build_object('applied',p_apply is true,'tickets',n_tickets,'attachments_or_device',n_media,
   'rate_buckets',n_limits,'audit',n_audit);
end $$;
revoke all on function admin_private.feedback_retention(boolean) from public,anon,authenticated,service_role;
commit;
