-- SCRUM-51: show the affected bookings before an admin closes sessions.
-- Run in Supabase > SQL Editor BEFORE using the new "Close sessions" window.
-- Safe to run again. Needs krp_play/database/admin_session_closure.sql first.
--
-- 1. preview_session_closure  reads only: who is affected, how much to refund.
-- 2. close_previewed_sessions closes only if the bookings are still the ones the
--    admin saw, then records who closed it, when and why.
-- The closing itself is still done by admin_set_session_closure. No money moves.

begin;

-- Kept even after a session is opened again (time_slots.locked_* is cleared).
create table if not exists public.session_closures (
  id uuid primary key default gen_random_uuid(),
  facility_id uuid not null references public.facilities(id),
  slot_date date not null,
  start_times time[] not null,
  reason text not null,
  closed_by uuid not null,
  closed_at timestamptz not null default now(),
  bookings_affected integer not null,
  refund_total numeric not null
);
alter table public.session_closures enable row level security;
revoke all on public.session_closures from public, anon, authenticated;
grant select on public.session_closures to authenticated;
drop policy if exists session_closures_admin_read on public.session_closures;
create policy session_closures_admin_read on public.session_closures
  for select to authenticated using (public.is_admin());

create or replace function public.preview_session_closure(
  p_facility_id uuid, p_date date, p_start_times time[]
) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_result jsonb;
begin
  if auth.uid() is null or public.is_admin() is not true then
    raise exception using errcode = '42501', message = 'Admin access required';
  end if;
  select jsonb_build_object(
    'affected', coalesce(jsonb_agg(jsonb_build_object(
        'item_id', i.id,
        'booking_id', b.id,
        'booking_reference', b.booking_reference,
        'student_name', coalesce(p.full_name, b.customer_name),
        'matric_number', coalesce(p.matric_number, b.customer_matric_number),
        'start_time', s.start_time,
        'refund_amount', i.price
      ) order by s.start_time) filter (where i.status = 'confirmed'), '[]'::jsonb),
    'refund_total', coalesce(sum(i.price) filter (where i.status = 'confirmed'), 0),
    -- Someone is paying right now; closing must wait for the result.
    'pending_holds', count(*) filter (
      where i.status = 'pending_payment' and b.status = 'pending_payment'))
  into v_result
  from public.time_slots s
    join public.booking_items i on i.time_slot_id = s.id
    join public.bookings b on b.id = i.booking_id
    left join public.profiles p on p.id = b.user_id
  where s.facility_id = p_facility_id and s.slot_date = p_date
    and s.start_time = any(p_start_times)
    and i.status in ('confirmed', 'pending_payment');
  return v_result;
end $$;

create or replace function public.close_previewed_sessions(
  p_facility_id uuid, p_date date, p_start_times time[], p_reason text,
  p_seen_item_ids uuid[]
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_preview jsonb;
  v_now_ids uuid[];
  v_result jsonb;
begin
  if auth.uid() is null or public.is_admin() is not true then
    raise exception using errcode = '42501', message = 'Admin access required';
  end if;
  -- Same lock as reserve_cart, so no booking can slip in after this check.
  perform pg_advisory_xact_lock(hashtextextended('krp_checkout_v1', 0));
  v_preview := public.preview_session_closure(p_facility_id, p_date, p_start_times);
  select coalesce(array_agg((a->>'item_id')::uuid order by a->>'item_id'), '{}')
    into v_now_ids from jsonb_array_elements(v_preview->'affected') a;
  if v_now_ids is distinct from (
    select coalesce(array_agg(x order by x::text), '{}')
      from unnest(coalesce(p_seen_item_ids, '{}')) x
  ) then
    raise exception 'CLOSURE_PREVIEW_CHANGED';
  end if;

  v_result := public.admin_set_session_closure(
    p_facility_id, p_date, p_start_times, true, p_reason);

  insert into public.session_closures(facility_id, slot_date, start_times,
      reason, closed_by, bookings_affected, refund_total)
  values (p_facility_id, p_date, p_start_times, btrim(p_reason), auth.uid(),
      (select count(distinct a->>'booking_id')
         from jsonb_array_elements(v_preview->'affected') a),
      (v_preview->>'refund_total')::numeric);
  return v_result;
end $$;

revoke all on function public.preview_session_closure(uuid, date, time[])
  from public, anon;
revoke all on function public.close_previewed_sessions(uuid, date, time[], text, uuid[])
  from public, anon;
grant execute on function public.preview_session_closure(uuid, date, time[])
  to authenticated;
grant execute on function public.close_previewed_sessions(uuid, date, time[], text, uuid[])
  to authenticated;

commit;
