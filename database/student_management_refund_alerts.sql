-- Extend the existing SCRUM-19 inbox and push queue without changing refund/payment state.
-- Requires the installed SCRUM-19 schema and one-time dispatch ticket worker.
begin;
set local lock_timeout='5s';
alter table public.admin19_alerts drop constraint admin19_alerts_kind_check;
alter table public.admin19_alerts add constraint admin19_alerts_kind_check
  check(kind in ('report','booking','refund_cancelled'));

create policy student_refund_read on public.admin19_alerts for select to authenticated
  using (recipient=(select auth.uid()) and kind='refund_cancelled'
    and not (select public.is_admin()));
create policy student_refund_read_update on public.admin19_alerts for update to authenticated
  using (recipient=(select auth.uid()) and kind='refund_cancelled'
    and not (select public.is_admin()))
  with check (recipient=(select auth.uid()) and kind='refund_cancelled'
    and not (select public.is_admin()));
alter policy admin19_read on public.admin19_alerts
  using (recipient=(select auth.uid()) and kind in ('booking','report') and (select public.is_admin()));
alter policy admin19_update on public.admin19_alerts
  using (recipient=(select auth.uid()) and kind in ('booking','report') and (select public.is_admin()))
  with check (recipient=(select auth.uid()) and kind in ('booking','report') and (select public.is_admin()));

create or replace function public.admin19_device(t text, enabled boolean)
returns void language plpgsql security definer set search_path='' as $$
begin
  if enabled is not true then
    delete from public.admin19_devices where owner_id=auth.uid() and token=t;
    return;
  end if;
  if auth.uid() is null or not exists(select 1 from public.profiles where id=auth.uid() and role in ('admin','student'))
    then raise exception 'Signed-in admin or student required'; end if;
  delete from public.admin19_devices where token=t and owner_id<>auth.uid();
  insert into public.admin19_devices(token,owner_id) values(t,auth.uid()) on conflict do nothing;
end $$;
revoke all on function public.admin19_device from public,anon;
grant execute on function public.admin19_device to authenticated;

-- Deferred until the management cancellation and refund are both persisted.
-- Never emit from a generic student refund or an unpaid/demo reservation.
create or replace function checkout_private.student_management_refund_alert()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  with added as (
    insert into public.admin19_alerts(recipient,kind,source_id)
      select b.user_id,'refund_cancelled',r.id
      from public.refunds r
      join public.bookings b on b.id=r.booking_id
      join public.profiles s on s.id=b.user_id and s.role='student'
      join public.payments p on p.id=r.payment_id and p.booking_id=b.id and p.status='paid'
      where r.id=new.id and r.amount>0 and b.is_demo is not true
      and r.reason like 'Facility closed by KRP Management%'
      and r.status in ('awaiting_action','processing','pending')
      and (
        (r.booking_item_id is not null and exists (
          select 1 from public.booking_items i where i.id=r.booking_item_id
            and i.booking_id=b.id and i.status='cancelled_by_management'))
        or (r.booking_item_id is null and lower(b.status)='cancelled_by_management')
      )
      on conflict do nothing returning id,recipient
  )
  insert into public.admin19_jobs(alert,device)
    select a.id,d.token from added a join public.admin19_devices d on d.owner_id=a.recipient;
  return new;
exception when others then
  raise warning 'Student refund alert failed (%)',sqlstate;
  return new;
end $$;
revoke all on function checkout_private.student_management_refund_alert() from public,anon,authenticated;
create constraint trigger student_management_refund_alert
  after insert on public.refunds deferrable initially deferred
  for each row execute function checkout_private.student_management_refund_alert();

create or replace function public.admin19_claim() returns table(a uuid,t text,k text)
language sql security definer set search_path='' as $$
 with picked as (
 select j.alert,j.device,n.kind from public.admin19_jobs j
 join public.admin19_alerts n on n.id=j.alert
 join public.admin19_devices d on d.token=j.device and d.owner_id=n.recipient
 join public.profiles p on p.id=n.recipient
   and ((p.role='admin' and n.kind in ('booking','report')) or (p.role='student' and n.kind='refund_cancelled'))
 where j.due<=now() and j.tries<5 and not n.is_read and n.created_at>now()-interval '1 day'
 order by j.due limit 10 for update of j skip locked)
 update public.admin19_jobs j set tries=tries+1,due=now()+interval '3 minutes'
 from picked x where j.alert=x.alert and j.device=x.device returning j.alert,j.device,x.kind
$$;
revoke all on function public.admin19_claim() from public,anon,authenticated;
grant execute on function public.admin19_claim() to service_role;

create or replace function admin19_private.dispatch() returns void
language plpgsql security definer set search_path='' as $$
begin
 delete from admin19_private.tickets where expires<=now();
 if exists(select from public.admin19_jobs j join public.admin19_alerts a on a.id=j.alert
 join public.admin19_devices d on d.token=j.device and d.owner_id=a.recipient
 join public.profiles p on p.id=a.recipient and
   ((p.role='admin' and a.kind in ('booking','report')) or (p.role='student' and a.kind='refund_cancelled'))
 where j.due<=now() and j.tries<5 and not a.is_read and a.created_at>now()-interval '1 day') then
  perform admin19_private.request_dispatch();
 end if;
end $$;
revoke all on function admin19_private.dispatch() from public,anon,authenticated;
notify pgrst,'reload schema';
commit;
