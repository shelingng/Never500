-- Expired holds (SCRUM-80) and removal of the old Billplz functions.
-- Run this whole file in Supabase > SQL Editor. Safe to run again.
-- HitPay payments are confirmed in hitpay_payment.sql.

-- SCRUM-80: release reservations whose 10-minute hold is over.
-- Returns how many bookings were expired.
create or replace function public.expire_unpaid_bookings()
returns integer
language plpgsql security definer set search_path = '' as $$
declare
  v_count integer;
begin
  with expired as (
    update public.bookings set status = 'expired', updated_at = now()
    where status = 'pending_payment' and payment_deadline <= now()
    returning id
  ), released as (
    update public.booking_items set status = 'expired'
    where status = 'pending_payment' and booking_id in (select id from expired)
    returning 1
  )
  select count(*) into v_count from expired;
  return v_count;
end $$;

-- Only the backend (service_role) may call these, never the app.
revoke all on function public.expire_unpaid_bookings() from public, anon, authenticated;
grant execute on function public.expire_unpaid_bookings() to service_role;

-- Payments now go through HitPay only. Old Billplz payment rows and the
-- payments.billplz_id column are kept, so past bookings still show their payment.
drop function if exists public.claim_billplz_payment(uuid, uuid);
drop function if exists public.link_billplz_bill(uuid, text);
drop function if exists public.abandon_billplz_payment(uuid);
drop function if exists public.payment_collector_conflict(uuid, text);
drop function if exists public.confirm_billplz_payment(text, bigint, timestamptz, text);
