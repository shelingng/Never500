-- The live queue defaults due to clock_timestamp(), not transaction-start now().
-- Check the wall clock so freshly inserted jobs are sent immediately.
begin;
create or replace function admin19_private.dispatch_new_jobs()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if exists(select 1 from new_push_jobs where due<=clock_timestamp() and tries<5) then
    perform admin19_private.request_dispatch();
  end if;
  return null;
exception when others then
  raise warning 'Immediate notification dispatch failed (%)',sqlstate;
  return null;
end $$;
revoke all on function admin19_private.dispatch_new_jobs() from public,anon,authenticated;
commit;
