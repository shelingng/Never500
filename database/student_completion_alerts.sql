-- Student completion alerts. Requires existing SCRUM-19 queue and policies.
begin;
set local lock_timeout='5s';
alter table public.admin19_alerts drop constraint admin19_alerts_kind_check;
alter table public.admin19_alerts add constraint admin19_alerts_kind_check
  check (kind in ('report','booking','refund_cancelled','report_resolved','refund_completed'));
alter policy student_refund_read on public.admin19_alerts using
  (recipient=(select auth.uid()) and kind in ('refund_cancelled','report_resolved','refund_completed') and not (select public.is_admin()));
alter policy student_refund_read_update on public.admin19_alerts using
  (recipient=(select auth.uid()) and kind in ('refund_cancelled','report_resolved','refund_completed') and not (select public.is_admin()))
  with check (recipient=(select auth.uid()) and kind in ('refund_cancelled','report_resolved','refund_completed') and not (select public.is_admin()));

create or replace function admin19_private.student_completion_alert()
returns trigger language plpgsql security definer set search_path='' as $$
declare
  v_recipient uuid;
  v_kind text;
begin
  -- The triggering UPDATE has already passed the existing admin/RLS guards.
  if tg_table_schema <> 'public' then return new; end if;
  if tg_table_name = 'reports' then
    if new.status <> 'resolved' or old.status is not distinct from new.status
      or new.reviewed_by is null or new.reviewed_at is null then return new; end if;
    v_recipient := new.user_id;
    v_kind := 'report_resolved';
  elsif tg_table_name = 'refunds' then
    if new.status <> 'refunded' or old.status is not distinct from new.status
      or new.completed_at is null then return new; end if;
    select b.user_id into v_recipient from public.bookings b
      where b.id = new.booking_id and b.is_demo is not true;
    v_kind := 'refund_completed';
  else
    return new;
  end if;
  with added as (
    insert into public.admin19_alerts(recipient,kind,source_id)
      select p.id,v_kind,new.id from public.profiles p
      where p.id=v_recipient and p.role='student'
      on conflict (recipient,kind,source_id) do nothing returning id,recipient
  )
  insert into public.admin19_jobs(alert,device)
    select a.id,d.token from added a join public.admin19_devices d on d.owner_id=a.recipient
    on conflict do nothing;
  return new;
end $$;
revoke all on function admin19_private.student_completion_alert() from public,anon,authenticated;
drop trigger if exists student_report_resolved_alert on public.reports;
create trigger student_report_resolved_alert after update of status on public.reports
  for each row when (old.status is distinct from new.status and new.status='resolved')
  execute function admin19_private.student_completion_alert();
drop trigger if exists student_refund_completed_alert on public.refunds;
create trigger student_refund_completed_alert after update of status on public.refunds
  for each row when (old.status is distinct from new.status and new.status='refunded')
  execute function admin19_private.student_completion_alert();

CREATE OR REPLACE FUNCTION public.admin19_claim()
 RETURNS TABLE(a uuid, t text, k text)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
 with picked as (
 select j.alert,j.device,n.kind from public.admin19_jobs j
 join public.admin19_alerts n on n.id=j.alert
 join public.admin19_devices d on d.token=j.device and d.owner_id=n.recipient
 join public.profiles p on p.id=n.recipient
   and ((p.role='admin' and n.kind in ('booking','report')) or (p.role='student' and n.kind in ('refund_cancelled','report_resolved','refund_completed')))
 where j.due<=now() and j.tries<5 and not n.is_read and n.created_at>now()-interval '1 day'
 order by j.due limit 10 for update of j skip locked)
 update public.admin19_jobs j set tries=tries+1,due=now()+interval '3 minutes'
 from picked x where j.alert=x.alert and j.device=x.device returning j.alert,j.device,x.kind
$function$
;

CREATE OR REPLACE FUNCTION admin19_private.dispatch()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 delete from admin19_private.tickets where expires<=now();
 if exists(select from public.admin19_jobs j join public.admin19_alerts a on a.id=j.alert
 join public.admin19_devices d on d.token=j.device and d.owner_id=a.recipient
 join public.profiles p on p.id=a.recipient and
   ((p.role='admin' and a.kind in ('booking','report')) or (p.role='student' and a.kind in ('refund_cancelled','report_resolved','refund_completed')))
 where j.due<=now() and j.tries<5 and not a.is_read and a.created_at>now()-interval '1 day') then
  perform admin19_private.request_dispatch();
 end if;
end $function$
;

revoke all on function public.admin19_claim() from public,anon,authenticated;
grant execute on function public.admin19_claim() to service_role;
revoke all on function admin19_private.dispatch() from public,anon,authenticated;
commit;
