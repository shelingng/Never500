-- SCRUM-91: let a student cancel their own unpaid booking.
-- Run in Supabase > SQL Editor. Safe to run again.
--
-- Students cannot update bookings directly (atomic_checkout.sql), so before
-- this, "Cancel payment" did nothing without the Node backend and the held
-- slot stayed blocked. This does the same as the backend's cancel:
-- only the owner's own pending_payment booking, and never a paid one.
-- If HitPay later reports a payment for it, hitpay_payment.sql opens a refund.

begin;

create or replace function public.cancel_my_pending_booking(p_booking_id uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_status text;
begin
  if v_uid is null then
    raise exception 'Sign in to cancel a booking.' using errcode = '42501';
  end if;

  select status into v_status from public.bookings
  where id = p_booking_id and user_id = v_uid
  for update;
  if not found then return 'not_found'; end if;

  -- Already settled one way or another: report what it is now.
  if v_status <> 'pending_payment' then return v_status; end if;
  if exists (select 1 from public.payments
             where booking_id = p_booking_id and status = 'paid') then
    return 'confirmed';
  end if;

  update public.bookings set status = 'cancelled', updated_at = now()
  where id = p_booking_id;
  update public.booking_items set status = 'cancelled'
  where booking_id = p_booking_id and status = 'pending_payment';
  update public.payments set status = 'cancelled'
  where booking_id = p_booking_id and status = 'pending';
  return 'cancelled';
end $$;

revoke all on function public.cancel_my_pending_booking(uuid) from public, anon;
grant execute on function public.cancel_my_pending_booking(uuid) to authenticated;

commit;

-- Undo:
-- drop function if exists public.cancel_my_pending_booking(uuid);
