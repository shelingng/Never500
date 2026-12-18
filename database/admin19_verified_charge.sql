-- Apply only after the existing SCRUM-19 notification schema is installed.
-- No backfill, no payment writes, and existing grants are preserved.
begin;
create or replace function public.admin19_emit(k text, src uuid) returns void language plpgsql security definer set search_path='' as $$
begin
 if k='booking' then
  if not exists(select from public.bookings b join public.profiles s on s.id=b.user_id
    where b.id=src and s.role='student' and b.status='confirmed' and not b.is_demo
    and exists(select from public.payments p where p.booking_id=b.id and p.status='paid'
    and p.payment_gateway='hitpay'
    and nullif(btrim(p.hitpay_payment_request_id),'') is not null
    and nullif(btrim(p.transaction_reference),'') is not null
    and btrim(p.transaction_reference)<>btrim(p.hitpay_payment_request_id)
    and p.paid_at is not null and p.currency='MYR' and p.amount=b.total_amount)) then return; end if;
 elsif k='report' then
  if not exists(select from public.reports r join public.profiles s on s.id=r.user_id where r.id=src and s.role='student') then return; end if;
 else raise exception 'Unknown event'; end if;
 with added as (
 insert into public.admin19_alerts(recipient,kind,source_id)
 select id,k,src from public.profiles where role='admin' on conflict do nothing returning id,recipient)
 insert into public.admin19_jobs(alert,device) select a.id,d.token from added a join public.admin19_devices d on d.owner_id=a.recipient;
end $$;
revoke all on function public.admin19_emit from public,anon,authenticated;
grant execute on function public.admin19_emit to service_role;
commit;
