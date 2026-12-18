set local lock_timeout='3s';
create table public.admin19_alerts(
 id uuid primary key default gen_random_uuid(), recipient uuid not null references public.profiles(id) on delete cascade,
 kind text not null check(kind in ('report','booking')), source_id uuid not null,
 created_at timestamptz not null default clock_timestamp(), is_read boolean not null default false,
 unique(recipient,kind,source_id));
create index admin19_history on public.admin19_alerts(recipient,created_at desc);
create table public.admin19_devices(
 token text primary key check(length(token) between 32 and 4096),
 owner_id uuid not null references public.profiles(id) on delete cascade, registered timestamptz default clock_timestamp() not null);
create table public.admin19_jobs(
 alert uuid references public.admin19_alerts on delete cascade,
 device text references public.admin19_devices on delete cascade,
 tries int not null default 0, due timestamptz not null default clock_timestamp(), primary key(alert,device));
alter table public.admin19_alerts enable row level security;
alter table public.admin19_devices enable row level security;
alter table public.admin19_jobs enable row level security;
revoke all on public.admin19_alerts,public.admin19_devices,public.admin19_jobs from public,anon,authenticated;
grant select,update(is_read) on public.admin19_alerts to authenticated;
create policy admin19_read on public.admin19_alerts for select to authenticated
 using (recipient=(select auth.uid()) and (select public.is_admin()));
create policy admin19_update on public.admin19_alerts for update to authenticated
 using (recipient=(select auth.uid()) and (select public.is_admin())) with check(recipient=(select auth.uid()) and (select public.is_admin()));
create function public.admin19_device(t text, enabled boolean) returns void language plpgsql security definer set search_path='' as $$
begin
 if enabled is not true then delete from public.admin19_devices where owner_id=auth.uid() and token=t; return; end if;
 if auth.uid() is null or not exists(select from public.profiles where id=auth.uid() and role='admin') then raise exception 'Admin required'; end if;
 delete from public.admin19_devices where token=t and owner_id<>auth.uid();
 insert into public.admin19_devices(token,owner_id) values(t,auth.uid()) on conflict do nothing;
end $$;
revoke all on function public.admin19_device from public,anon;
grant execute on function public.admin19_device to authenticated;
-- Called only by report trigger or trusted server after verified payment commit.
create function public.admin19_emit(k text, src uuid) returns void language plpgsql security definer set search_path='' as $$
begin
 if k='booking' then
  if not exists(select from public.bookings b join public.profiles s on s.id=b.user_id
    where b.id=src and s.role='student' and b.status='confirmed' and not b.is_demo
    and exists(select from public.payments p where p.booking_id=b.id and p.status='paid'
    and p.payment_gateway='hitpay' and p.hitpay_payment_request_id is not null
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
create function public.admin19_report() returns trigger language plpgsql security definer set search_path='' as $$
begin
 perform public.admin19_emit('report',new.id);
 return new;
exception when others then
 raise warning 'Admin alert failed (%)',sqlstate;
 return new;
end $$;
revoke all on function public.admin19_report from public,anon,authenticated;
create trigger admin19_report after insert on public.reports for each row execute function public.admin19_report();
create function public.admin19_claim() returns table(a uuid,t text,k text) language sql security definer set search_path='' as $$
 with picked as (
 select j.alert,j.device,n.kind from public.admin19_jobs j
 join public.admin19_alerts n on n.id=j.alert
 join public.admin19_devices d on d.token=j.device and d.owner_id=n.recipient
 join public.profiles p on p.id=n.recipient and p.role='admin'
 where j.due<=now() and j.tries<5 and not n.is_read and n.created_at>now()-interval '1 day'
 order by j.due limit 10 for update of j skip locked)
 update public.admin19_jobs j set tries=tries+1,due=now()+interval '3 minutes'
 from picked x where j.alert=x.alert and j.device=x.device returning j.alert,j.device,x.kind
$$;
create function public.admin19_finish(a uuid,t text,expired boolean) returns void language plpgsql security definer set search_path='' as $$
begin
 delete from public.admin19_jobs where alert=a and device=t;
 if expired then delete from public.admin19_devices where token=t; end if;
end $$;
revoke all on function public.admin19_claim,public.admin19_finish from public,anon,authenticated;
grant execute on function public.admin19_claim,public.admin19_finish to service_role;
alter publication supabase_realtime add table public.admin19_alerts;


create function public.admin19_confirmed() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_table_name='bookings' then
   perform public.admin19_emit('booking',new.id);
 else
   perform public.admin19_emit('booking',new.booking_id);
 end if;
 return new;
exception when others then
 raise warning 'Admin booking alert failed (%)',sqlstate;
 return new;
end $$;
revoke all on function public.admin19_confirmed from public,anon,authenticated;
create trigger admin19_confirmed after insert or update of status on public.bookings
for each row when(new.status='confirmed' and not new.is_demo) execute function public.admin19_confirmed();
create trigger admin19_paid after insert or update of status on public.payments
for each row when(new.status='paid' and new.payment_gateway='hitpay') execute function public.admin19_confirmed();
notify pgrst, 'reload schema';
