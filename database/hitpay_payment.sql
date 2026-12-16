-- HitPay sandbox payments for the hosted payments table.
-- Run this whole file once, as one transaction, in the Supabase SQL editor.
-- It does not delete payment rows, bookings, or Billplz values.
-- payments_amount_check (amount >= 0) is left unchanged.
-- Do not rerun atomic_checkout.sql.
--
-- payment_method stays NOT NULL. Until HitPay reports the method the student
-- used, the row stores awaiting_method. It is not recorded as fpx or cash.
-- Students still cannot insert or update payments. Only service_role can call
-- the functions below.

begin;

alter table public.payments add column if not exists updated_at timestamptz;
alter table public.payments alter column updated_at set default now();
alter table public.payments add column if not exists currency text;
alter table public.payments add column if not exists hitpay_payment_request_id text;
alter table public.payments add column if not exists hitpay_checkout_url text;
alter table public.payments add column if not exists hitpay_payment_method text;

-- Existing rows already use fpx, touch_n_go_ewallet, or cash, so validation
-- succeeds without rewriting them. New writes must use this list immediately.
alter table public.payments drop constraint payments_payment_method_allowed_check;
alter table public.payments add constraint payments_payment_method_allowed_check
  check (payment_method in (
    'fpx',
    'touch_n_go_ewallet',
    'cash',
    'awaiting_method',
    'card',
    'paynow_online',
    'grabpay_direct',
    'grabpay_paylater',
    'shopee_pay',
    'shopee_pay_later',
    'atome',
    'atome_qr',
    'touch_n_go',
    'duitnow'
  )) not valid;
alter table public.payments validate constraint payments_payment_method_allowed_check;

create unique index if not exists uq_payments_hitpay_request
  on public.payments (hitpay_payment_request_id)
  where hitpay_payment_request_id is not null;

create unique index if not exists uq_payments_one_open_hitpay
  on public.payments (booking_id)
  where payment_gateway = 'hitpay'
    and status in ('creating', 'unknown', 'pending', 'review');

create or replace function public.claim_hitpay_checkout(
  p_user_id uuid,
  p_booking_id uuid
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_now timestamptz := clock_timestamp();
  v_booking public.bookings%rowtype;
  v_payment public.payments%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', current_setting('request.jwt.claim.role', true), '')
     is distinct from 'service_role' then
    raise exception using errcode = '42501', message = 'FORBIDDEN';
  end if;
  if p_user_id is null or p_booking_id is null then
    raise exception 'INVALID_BOOKING';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('krp_checkout_v1', 0));
  with expired as (
    update public.bookings set status = 'expired', updated_at = v_now
    where status = 'pending_payment' and payment_deadline <= v_now
    returning id
  )
  update public.booking_items set status = 'expired'
  where status = 'pending_payment' and booking_id in (select id from expired);

  select * into v_booking from public.bookings where id = p_booking_id for update;
  if not found or v_booking.user_id is distinct from p_user_id then
    return jsonb_build_object('action', 'not_found');
  end if;
  if v_booking.status = 'confirmed' then
    return jsonb_build_object(
      'action', 'confirmed',
      'booking_id', v_booking.id,
      'reference', v_booking.booking_reference,
      'amount', v_booking.total_amount,
      'currency', 'MYR',
      'booking_status', 'confirmed'
    );
  end if;
  if v_booking.status is distinct from 'pending_payment'
     or v_booking.payment_deadline is null
     or v_booking.payment_deadline <= v_now then
    return jsonb_build_object('action', 'hold_expired');
  end if;
  if v_booking.total_amount is null or v_booking.total_amount < 0.30
     or v_booking.booking_reference is null then
    return jsonb_build_object('action', 'amount_rejected');
  end if;
  -- A Billplz bill, cash payment, or any other paid row blocks a second collection.
  if exists (
    select 1 from public.payments
    where booking_id = v_booking.id
      and status = 'paid'
      and coalesce(payment_gateway, '') is distinct from 'hitpay'
  ) or exists (
    select 1 from public.payments
    where booking_id = v_booking.id
      and status in ('pending', 'paid', 'creating', 'unknown', 'review')
      and (
        payment_gateway = 'billplz'
        or (billplz_id is not null and coalesce(payment_gateway, '') is distinct from 'hitpay')
      )
  ) then
    return jsonb_build_object('action', 'other_gateway');
  end if;

  select * into v_payment from public.payments
  where booking_id = v_booking.id and payment_gateway = 'hitpay'
    and status in ('creating', 'unknown', 'pending', 'review')
  order by created_at desc nulls last
  limit 1
  for update;

  if found then
    if v_payment.status = 'review' then
      return jsonb_build_object(
        'action', 'review',
        'payment_id', v_payment.id,
        'request_id', v_payment.hitpay_payment_request_id,
        'booking_id', v_booking.id,
        'reference', v_booking.booking_reference,
        'amount', v_booking.total_amount,
        'currency', 'MYR'
      );
    end if;
    if v_payment.status = 'pending' and v_payment.hitpay_payment_request_id is not null then
      return jsonb_build_object(
        'action', 'reuse',
        'payment_id', v_payment.id,
        'request_id', v_payment.hitpay_payment_request_id,
        'payment_url', v_payment.hitpay_checkout_url,
        'booking_id', v_booking.id,
        'reference', v_booking.booking_reference,
        'amount', v_booking.total_amount,
        'currency', 'MYR',
        'payment_deadline', v_booking.payment_deadline,
        'booking_status', v_booking.status
      );
    end if;
    if v_payment.status = 'creating'
       and coalesce(v_payment.updated_at, v_payment.created_at, v_now) > v_now - interval '3 minutes' then
      return jsonb_build_object('action', 'in_progress', 'payment_id', v_payment.id);
    end if;
    return jsonb_build_object(
      'action', 'lookup',
      'payment_id', v_payment.id,
      'booking_id', v_booking.id,
      'reference', v_booking.booking_reference,
      'amount', v_booking.total_amount,
      'currency', 'MYR',
      'payment_deadline', v_booking.payment_deadline,
      'email_hint', null
    );
  end if;

  insert into public.payments (
    booking_id, amount, payment_method, currency, status, payment_gateway, created_at, updated_at
  ) values (
    v_booking.id, v_booking.total_amount, 'awaiting_method', 'MYR', 'creating', 'hitpay', v_now, v_now
  ) returning * into v_payment;

  return jsonb_build_object(
    'action', 'create',
    'payment_id', v_payment.id,
    'booking_id', v_booking.id,
    'reference', v_booking.booking_reference,
    'amount', v_booking.total_amount,
    'currency', 'MYR',
    'payment_deadline', v_booking.payment_deadline
  );
end $$;

create or replace function public.begin_hitpay_post(p_payment_id uuid)
returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_booking_id uuid;
  v_payment public.payments%rowtype;
  v_now timestamptz := clock_timestamp();
begin
  if coalesce(auth.jwt() ->> 'role', current_setting('request.jwt.claim.role', true), '')
     is distinct from 'service_role' then
    raise exception using errcode = '42501', message = 'FORBIDDEN';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('krp_checkout_v1', 0));
  select booking_id into v_booking_id from public.payments where id = p_payment_id;
  if not found then return 'missing'; end if;
  perform 1 from public.bookings where id = v_booking_id for update;
  select * into v_payment from public.payments where id = p_payment_id for update;
  if v_payment.status = 'pending' and v_payment.hitpay_payment_request_id is not null then
    return 'already_linked';
  end if;
  -- A fresh creating row belongs to the request that just inserted it.
  -- Another caller must wait. It must not start its own HitPay request.
  if v_payment.status = 'creating'
     and v_payment.hitpay_payment_request_id is null
     and coalesce(v_payment.updated_at, v_payment.created_at) > v_now - interval '3 minutes' then
    return 'in_progress';
  end if;
  -- Unknown and stale creating rows may already exist at HitPay. Search only.
  return 'blocked';
end $$;

drop function if exists public.link_hitpay_request(uuid, text, text, text, numeric, text);

create or replace function public.link_hitpay_request(
  p_payment_id uuid,
  p_reference text,
  p_request_id text,
  p_url text,
  p_amount numeric,
  p_currency text,
  p_status text default 'pending'
) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_booking_id uuid;
  v_payment public.payments%rowtype;
  v_booking public.bookings%rowtype;
  v_now timestamptz := clock_timestamp();
begin
  if coalesce(auth.jwt() ->> 'role', current_setting('request.jwt.claim.role', true), '')
     is distinct from 'service_role' then
    raise exception using errcode = '42501', message = 'FORBIDDEN';
  end if;
  if p_request_id is null or p_reference is null or p_currency is null
     or upper(p_currency) is distinct from 'MYR' or p_amount is null
     or coalesce(p_status, 'pending') not in ('pending', 'failed') then
    return 'rejected';
  end if;
  if p_url is not null
     and p_url !~ '^https://(checkout|securecheckout)\.sandbox\.hit-pay\.com(/|$)' then
    return 'rejected_url';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('krp_checkout_v1', 0));
  if p_payment_id is not null then
    select booking_id into v_booking_id from public.payments where id = p_payment_id;
  else
    select id into v_booking_id from public.bookings where booking_reference = p_reference;
  end if;
  if v_booking_id is null then return 'unknown_request'; end if;
  select * into v_booking from public.bookings where id = v_booking_id for update;
  if v_booking.booking_reference is distinct from p_reference then return 'reference_mismatch'; end if;
  if round(v_booking.total_amount * 100)::bigint is distinct from round(p_amount * 100)::bigint then
    return 'amount_mismatch';
  end if;

  if p_payment_id is not null then
    select * into v_payment from public.payments where id = p_payment_id for update;
  else
    select * into v_payment from public.payments
    where booking_id = v_booking.id and payment_gateway = 'hitpay'
      and status in ('creating', 'unknown', 'pending', 'review')
    order by created_at desc nulls last
    limit 1
    for update;
  end if;
  if not found or v_payment.booking_id is distinct from v_booking.id then
    return 'unknown_request';
  end if;
  if v_payment.hitpay_payment_request_id is not null
     and v_payment.hitpay_payment_request_id is distinct from p_request_id then
    return 'conflict';
  end if;

  update public.payments set
    hitpay_payment_request_id = p_request_id,
    hitpay_checkout_url = coalesce(p_url, hitpay_checkout_url),
    currency = 'MYR',
    amount = v_booking.total_amount,
    -- failed and abandoned stay terminal. A failed HitPay result is saved as
    -- failed in this same update, so it is never briefly pending.
    status = case
      when status in ('paid', 'failed', 'abandoned') then status
      when p_status = 'failed' then 'failed'
      else 'pending'
    end,
    updated_at = v_now
  where id = v_payment.id;
  return 'linked';
end $$;

create or replace function public.mark_hitpay_checkout_unknown(p_payment_id uuid)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_booking_id uuid;
begin
  if coalesce(auth.jwt() ->> 'role', current_setting('request.jwt.claim.role', true), '')
     is distinct from 'service_role' then
    raise exception using errcode = '42501', message = 'FORBIDDEN';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('krp_checkout_v1', 0));
  select booking_id into v_booking_id from public.payments where id = p_payment_id;
  if v_booking_id is null then return; end if;
  perform 1 from public.bookings where id = v_booking_id for update;
  update public.payments set status = 'unknown', updated_at = clock_timestamp()
  where id = p_payment_id and status = 'creating' and hitpay_payment_request_id is null;
end $$;

create or replace function public.abandon_hitpay_checkout(p_payment_id uuid)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_booking_id uuid;
begin
  if coalesce(auth.jwt() ->> 'role', current_setting('request.jwt.claim.role', true), '')
     is distinct from 'service_role' then
    raise exception using errcode = '42501', message = 'FORBIDDEN';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('krp_checkout_v1', 0));
  select booking_id into v_booking_id from public.payments where id = p_payment_id;
  if v_booking_id is null then return; end if;
  perform 1 from public.bookings where id = v_booking_id for update;
  update public.payments set status = 'abandoned', updated_at = clock_timestamp()
  where id = p_payment_id and status in ('creating', 'unknown')
    and hitpay_payment_request_id is null;
end $$;

create or replace function public.mark_hitpay_review(p_payment_id uuid, p_request_id text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_booking_id uuid;
begin
  if coalesce(auth.jwt() ->> 'role', current_setting('request.jwt.claim.role', true), '')
     is distinct from 'service_role' then
    raise exception using errcode = '42501', message = 'FORBIDDEN';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('krp_checkout_v1', 0));
  select booking_id into v_booking_id from public.payments where id = p_payment_id;
  if v_booking_id is null then return; end if;
  perform 1 from public.bookings where id = v_booking_id for update;
  update public.payments set
    status = 'review',
    hitpay_payment_request_id = coalesce(hitpay_payment_request_id, p_request_id),
    updated_at = clock_timestamp()
  where id = p_payment_id and status <> 'paid';
end $$;

-- Results: confirmed | confirmed_late | refund_required | already_paid |
-- amount_mismatch | currency_mismatch | reference_mismatch | unknown_request | not_completed
create or replace function public.confirm_hitpay_payment(
  p_request_id text,
  p_amount numeric,
  p_currency text,
  p_reference text,
  p_paid_at timestamptz,
  p_transaction_ref text,
  p_payment_method text
) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_booking_id uuid;
  v_payment public.payments%rowtype;
  v_booking public.bookings%rowtype;
  v_now timestamptz := clock_timestamp();
  v_reported text := nullif(lower(btrim(p_payment_method)), '');
  v_method text;
begin
  if coalesce(auth.jwt() ->> 'role', current_setting('request.jwt.claim.role', true), '')
     is distinct from 'service_role' then
    raise exception using errcode = '42501', message = 'FORBIDDEN';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('krp_checkout_v1', 0));
  select booking_id into v_booking_id from public.payments
  where hitpay_payment_request_id = p_request_id;
  if not found then return 'unknown_request'; end if;

  select * into v_booking from public.bookings where id = v_booking_id for update;
  select * into v_payment from public.payments
  where hitpay_payment_request_id = p_request_id for update;
  if not found then return 'unknown_request'; end if;
  if v_payment.status = 'paid' then return 'already_paid'; end if;

  if p_currency is null or upper(p_currency) is distinct from 'MYR'
     or v_payment.currency is distinct from 'MYR' then
    update public.payments set status = 'review', updated_at = v_now
    where id = v_payment.id;
    return 'currency_mismatch';
  end if;
  if p_amount is null
     or round(p_amount * 100)::bigint is distinct from round(v_payment.amount * 100)::bigint
     or round(p_amount * 100)::bigint is distinct from round(v_booking.total_amount * 100)::bigint then
    update public.payments set status = 'review', updated_at = v_now
    where id = v_payment.id;
    return 'amount_mismatch';
  end if;
  if p_reference is null or p_reference is distinct from v_booking.booking_reference then
    update public.payments set status = 'review', updated_at = v_now
    where id = v_payment.id;
    return 'reference_mismatch';
  end if;

  -- Keep awaiting_method when HitPay has not reported a known method.
  -- Never substitute fpx or cash.
  v_method := v_payment.payment_method;
  if v_reported in (
    'fpx', 'touch_n_go_ewallet', 'cash',
    'card', 'paynow_online', 'grabpay_direct', 'grabpay_paylater',
    'shopee_pay', 'shopee_pay_later', 'atome', 'atome_qr',
    'touch_n_go', 'duitnow'
  ) then
    v_method := v_reported;
  end if;

  -- Another gateway already collected this booking. Keep the HitPay money as
  -- evidence, but do not confirm the sessions again.
  if exists (
    select 1 from public.payments
    where booking_id = v_booking.id
      and id <> v_payment.id
      and status = 'paid'
  ) then
    update public.payments set
      status = 'paid',
      payment_method = v_method,
      paid_at = coalesce(p_paid_at, v_now),
      transaction_reference = coalesce(p_transaction_ref, p_request_id),
      hitpay_payment_method = coalesce(v_reported, hitpay_payment_method),
      updated_at = v_now
    where id = v_payment.id and status <> 'paid';
    insert into public.refunds (
      refund_reference, booking_id, payment_id, amount, reason,
      refund_method, refund_channel, status, created_at, updated_at
    )
    select
      'RF-LATE-' || upper(left(replace(v_payment.id::text, '-', ''), 8)),
      v_booking.id, v_payment.id, v_payment.amount,
      'HitPay sandbox payment arrived after another payment was already recorded',
      'manual', 'bank_transfer', 'awaiting_action', v_now, v_now
    where not exists (
      select 1 from public.refunds r where r.payment_id = v_payment.id
    );
    return 'refund_required';
  end if;

  update public.payments set
    status = 'paid',
    payment_method = v_method,
    paid_at = coalesce(p_paid_at, v_now),
    transaction_reference = coalesce(p_transaction_ref, p_request_id),
    hitpay_payment_method = coalesce(v_reported, hitpay_payment_method),
    updated_at = v_now
  where id = v_payment.id;

  if v_booking.status = 'pending_payment' and v_booking.payment_deadline > v_now then
    update public.bookings set status = 'confirmed', updated_at = v_now where id = v_booking.id;
    update public.booking_items set status = 'confirmed'
    where booking_id = v_booking.id and status = 'pending_payment';
    return 'confirmed';
  end if;

  if v_booking.status in ('pending_payment', 'expired') then
    begin
      perform 1 from public.time_slots t
      where t.id in (
        select i.time_slot_id from public.booking_items i where i.booking_id = v_booking.id
      )
      order by t.id
      for update;
      if exists (
        select 1 from public.booking_items i
        join public.time_slots t on t.id = i.time_slot_id
        where i.booking_id = v_booking.id
          and (t.is_available = false
               or t.closure_batch_id is not null
               or (t.slot_date + t.start_time) <= (v_now at time zone 'Asia/Kuala_Lumpur'))
      ) or exists (
        select 1 from public.booking_items mine
        join public.booking_items other
          on other.time_slot_id = mine.time_slot_id
         and other.booking_id <> mine.booking_id
         and other.status in ('pending_payment', 'confirmed')
        where mine.booking_id = v_booking.id
      ) then
        raise exception 'SLOT_UNAVAILABLE';
      end if;
      update public.booking_items set status = 'confirmed'
      where booking_id = v_booking.id and status in ('pending_payment', 'expired');
      update public.bookings set status = 'confirmed', updated_at = v_now
      where id = v_booking.id;
      return 'confirmed_late';
    exception when unique_violation or raise_exception then
      null;
    end;
  end if;

  update public.bookings set status = 'expired', updated_at = v_now
  where id = v_booking.id and status = 'pending_payment';
  update public.booking_items set status = 'expired'
  where booking_id = v_booking.id and status = 'pending_payment';

  insert into public.refunds (
    refund_reference, booking_id, payment_id, amount, reason,
    refund_method, refund_channel, status, created_at, updated_at
  )
  select
    'RF-LATE-' || upper(left(replace(v_payment.id::text, '-', ''), 8)),
    v_booking.id, v_payment.id, v_payment.amount,
    'HitPay sandbox payment arrived after the hold ended and the session was no longer available',
    'manual', 'bank_transfer', 'awaiting_action', v_now, v_now
  where not exists (
    select 1 from public.refunds r where r.payment_id = v_payment.id
  );
  return 'refund_required';
end $$;

create or replace function public.record_hitpay_failure(p_request_id text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_booking_id uuid;
begin
  if coalesce(auth.jwt() ->> 'role', current_setting('request.jwt.claim.role', true), '')
     is distinct from 'service_role' then
    raise exception using errcode = '42501', message = 'FORBIDDEN';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('krp_checkout_v1', 0));
  select booking_id into v_booking_id from public.payments
  where hitpay_payment_request_id = p_request_id;
  if v_booking_id is null then return; end if;
  perform 1 from public.bookings where id = v_booking_id for update;
  update public.payments set status = 'failed', updated_at = clock_timestamp()
  where hitpay_payment_request_id = p_request_id and status in ('pending', 'unknown', 'creating');
end $$;

-- Used by the Billplz server before it creates a bill. HitPay uses the same
-- rule inside claim_hitpay_checkout. Failed and abandoned rows do not block.
create or replace function public.payment_collector_conflict(
  p_booking_id uuid,
  p_gateway text
) returns text
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(auth.jwt() ->> 'role', current_setting('request.jwt.claim.role', true), '')
     is distinct from 'service_role' then
    raise exception using errcode = '42501', message = 'FORBIDDEN';
  end if;
  if p_booking_id is null or p_gateway not in ('hitpay', 'billplz') then
    return 'rejected';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('krp_checkout_v1', 0));
  perform 1 from public.bookings where id = p_booking_id for update;
  if not found then return 'missing'; end if;

  if exists (
    select 1 from public.payments
    where booking_id = p_booking_id
      and status = 'paid'
      and coalesce(payment_gateway, '') is distinct from p_gateway
  ) then
    return 'other_gateway';
  end if;

  if p_gateway = 'billplz' and exists (
    select 1 from public.payments
    where booking_id = p_booking_id
      and payment_gateway = 'hitpay'
      and status in ('creating', 'unknown', 'pending', 'review', 'paid')
  ) then
    return 'other_gateway';
  end if;

  if p_gateway = 'hitpay' and exists (
    select 1 from public.payments
    where booking_id = p_booking_id
      and status in ('creating', 'unknown', 'pending', 'review', 'paid')
      and (
        payment_gateway = 'billplz'
        or (billplz_id is not null and coalesce(payment_gateway, '') is distinct from 'hitpay')
      )
  ) then
    return 'other_gateway';
  end if;
  return 'ok';
end $$;

-- Reserves the booking for Billplz before the Billplz API is called.
-- The row is inserted in this same locked transaction, so HitPay cannot start too.
create or replace function public.claim_billplz_payment(
  p_user_id uuid,
  p_booking_id uuid
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_now timestamptz := clock_timestamp();
  v_booking public.bookings%rowtype;
  v_payment public.payments%rowtype;
  v_payment_id uuid;
begin
  if coalesce(auth.jwt() ->> 'role', current_setting('request.jwt.claim.role', true), '')
     is distinct from 'service_role' then
    raise exception using errcode = '42501', message = 'FORBIDDEN';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('krp_checkout_v1', 0));
  select * into v_booking from public.bookings where id = p_booking_id for update;
  if not found or v_booking.user_id is distinct from p_user_id then
    return jsonb_build_object('action', 'not_found');
  end if;
  if v_booking.status is distinct from 'pending_payment'
     or v_booking.payment_deadline is null
     or v_booking.payment_deadline <= v_now then
    return jsonb_build_object('action', 'hold_expired');
  end if;
  if public.payment_collector_conflict(p_booking_id, 'billplz') = 'other_gateway' then
    return jsonb_build_object('action', 'other_gateway');
  end if;

  select * into v_payment from public.payments
  where booking_id = v_booking.id
    and (payment_gateway = 'billplz' or billplz_id is not null)
    and status in ('creating', 'pending')
  order by created_at desc nulls last
  limit 1
  for update;
  if found then
    if v_payment.billplz_id is not null then
      return jsonb_build_object('action', 'reuse', 'billplz_id', v_payment.billplz_id);
    end if;
    if coalesce(v_payment.updated_at, v_payment.created_at, v_now) > v_now - interval '3 minutes' then
      return jsonb_build_object('action', 'in_progress', 'payment_id', v_payment.id);
    end if;
    return jsonb_build_object('action', 'blocked', 'payment_id', v_payment.id);
  end if;

  insert into public.payments (
    booking_id, amount, payment_method, payment_gateway, status, created_at, updated_at
  ) values (
    v_booking.id, v_booking.total_amount, 'fpx', 'billplz', 'creating', v_now, v_now
  ) returning id into v_payment_id;
  return jsonb_build_object('action', 'create', 'payment_id', v_payment_id);
end $$;

create or replace function public.link_billplz_bill(
  p_payment_id uuid,
  p_billplz_id text
) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
begin
  if coalesce(auth.jwt() ->> 'role', current_setting('request.jwt.claim.role', true), '')
     is distinct from 'service_role' then
    raise exception using errcode = '42501', message = 'FORBIDDEN';
  end if;
  if p_payment_id is null or p_billplz_id is null or length(btrim(p_billplz_id)) = 0 then
    return 'rejected';
  end if;
  update public.payments set
    billplz_id = p_billplz_id,
    status = 'pending',
    updated_at = clock_timestamp()
  where id = p_payment_id
    and payment_gateway = 'billplz'
    and status = 'creating'
    and billplz_id is null
  returning id into v_id;
  if v_id is null then return 'missing'; end if;
  return 'linked';
end $$;

create or replace function public.abandon_billplz_payment(p_payment_id uuid)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(auth.jwt() ->> 'role', current_setting('request.jwt.claim.role', true), '')
     is distinct from 'service_role' then
    raise exception using errcode = '42501', message = 'FORBIDDEN';
  end if;
  update public.payments set status = 'abandoned', updated_at = clock_timestamp()
  where id = p_payment_id
    and payment_gateway = 'billplz'
    and status = 'creating'
    and billplz_id is null;
end $$;

revoke all on function public.claim_hitpay_checkout(uuid, uuid) from public, anon, authenticated;
revoke all on function public.begin_hitpay_post(uuid) from public, anon, authenticated;
revoke all on function public.link_hitpay_request(uuid, text, text, text, numeric, text, text) from public, anon, authenticated;
revoke all on function public.mark_hitpay_checkout_unknown(uuid) from public, anon, authenticated;
revoke all on function public.abandon_hitpay_checkout(uuid) from public, anon, authenticated;
revoke all on function public.mark_hitpay_review(uuid, text) from public, anon, authenticated;
revoke all on function public.confirm_hitpay_payment(text, numeric, text, text, timestamptz, text, text) from public, anon, authenticated;
revoke all on function public.record_hitpay_failure(text) from public, anon, authenticated;
revoke all on function public.payment_collector_conflict(uuid, text) from public, anon, authenticated;
revoke all on function public.claim_billplz_payment(uuid, uuid) from public, anon, authenticated;
revoke all on function public.link_billplz_bill(uuid, text) from public, anon, authenticated;
revoke all on function public.abandon_billplz_payment(uuid) from public, anon, authenticated;

grant execute on function public.claim_hitpay_checkout(uuid, uuid) to service_role;
grant execute on function public.begin_hitpay_post(uuid) to service_role;
grant execute on function public.link_hitpay_request(uuid, text, text, text, numeric, text, text) to service_role;
grant execute on function public.mark_hitpay_checkout_unknown(uuid) to service_role;
grant execute on function public.abandon_hitpay_checkout(uuid) to service_role;
grant execute on function public.mark_hitpay_review(uuid, text) to service_role;
grant execute on function public.confirm_hitpay_payment(text, numeric, text, text, timestamptz, text, text) to service_role;
grant execute on function public.record_hitpay_failure(text) to service_role;
grant execute on function public.payment_collector_conflict(uuid, text) to service_role;
grant execute on function public.claim_billplz_payment(uuid, uuid) to service_role;
grant execute on function public.link_billplz_bill(uuid, text) to service_role;
grant execute on function public.abandon_billplz_payment(uuid) to service_role;

commit;

-- Rollback, not part of the migration. Do not run it with the statements above.
-- It does not delete payment rows. Run it only as its own transaction.
--
-- begin;
-- drop function if exists public.record_hitpay_failure(text);
-- drop function if exists public.confirm_hitpay_payment(text, numeric, text, text, timestamptz, text, text);
-- drop function if exists public.mark_hitpay_review(uuid, text);
-- drop function if exists public.abandon_hitpay_checkout(uuid);
-- drop function if exists public.mark_hitpay_checkout_unknown(uuid);
-- drop function if exists public.link_hitpay_request(uuid, text, text, text, numeric, text, text);
-- drop function if exists public.link_hitpay_request(uuid, text, text, text, numeric, text);
-- drop function if exists public.abandon_billplz_payment(uuid);
-- drop function if exists public.link_billplz_bill(uuid, text);
-- drop function if exists public.claim_billplz_payment(uuid, uuid);
-- drop function if exists public.payment_collector_conflict(uuid, text);
-- drop function if exists public.begin_hitpay_post(uuid);
-- drop function if exists public.claim_hitpay_checkout(uuid, uuid);
-- drop index if exists public.uq_payments_one_open_hitpay;
-- drop index if exists public.uq_payments_hitpay_request;
--
-- Restore the original method check only when every row still uses an original
-- method. If this raises, the transaction stops and no row is changed.
-- do $$
-- begin
--   if exists (
--     select 1 from public.payments
--     where payment_method not in ('fpx', 'touch_n_go_ewallet', 'cash')
--   ) then
--     raise exception 'ROLLBACK_STOPPED: a payment uses a newer method. Leave the expanded check in place.';
--   end if;
-- end $$;
-- alter table public.payments drop constraint payments_payment_method_allowed_check;
-- alter table public.payments add constraint payments_payment_method_allowed_check
--   check (payment_method in ('fpx', 'touch_n_go_ewallet', 'cash')) not valid;
-- alter table public.payments validate constraint payments_payment_method_allowed_check;
--
-- Drop the added columns only when no HitPay evidence is stored.
-- do $$
-- begin
--   if exists (
--     select 1 from public.payments
--     where payment_gateway = 'hitpay' or hitpay_payment_request_id is not null
--   ) then
--     raise exception 'ROLLBACK_STOPPED: HitPay rows exist. Columns were kept. No payment row was deleted.';
--   end if;
-- end $$;
-- alter table public.payments drop column if exists hitpay_payment_method;
-- alter table public.payments drop column if exists hitpay_checkout_url;
-- alter table public.payments drop column if exists hitpay_payment_request_id;
-- alter table public.payments drop column if exists currency;
-- alter table public.payments drop column if exists updated_at;
-- commit;
