-- SCRUM-91: send refunds through the HitPay sandbox.
-- Run in Supabase > SQL Editor. Closing a paid session then refunds it by itself.
-- Safe to run again. Needs hitpay_payment.sql first, and
-- student_completion_alerts.sql for the "refund delayed" notification.
--
-- Manual refunds keep working as before. The only new rule for them: once HitPay
-- has been asked to send a refund, it cannot also be recorded as paid by hand.
-- Only the refund-hitpay-payment Edge Function (service_role) calls the functions.

begin;

alter table public.refunds add column if not exists hitpay_refund_id text;
-- When HitPay was asked. Empty again if HitPay said no.
alter table public.refunds add column if not exists hitpay_sent_at timestamptz;
-- Short lock, so two clicks do not run at the same time.
alter table public.refunds add column if not exists hitpay_claimed_at timestamptz;
-- Goes up only after HitPay said no, so a retry after no answer reuses its key.
alter table public.refunds add column if not exists hitpay_attempt integer not null default 1;
-- When to try again, because HitPay had not confirmed the payment yet.
alter table public.refunds add column if not exists hitpay_retry_at timestamptz;
-- Why HitPay said no. Shown to admins only.
alter table public.refunds add column if not exists admin_note text;

create unique index if not exists uq_refunds_hitpay_refund
  on public.refunds (hitpay_refund_id) where hitpay_refund_id is not null;

-- The app may not touch a refund that HitPay is handling or has handled.
create or replace function public.refund_hitpay_guard()
returns trigger language plpgsql security invoker set search_path = '' as $$
begin
  if current_user not in ('anon', 'authenticated') then return new; end if;
  if tg_op = 'INSERT' then
    new.hitpay_refund_id := null;
    new.hitpay_sent_at := null;
    new.hitpay_claimed_at := null;
    new.hitpay_attempt := 1;
    new.hitpay_retry_at := null;
    return new;
  end if;
  if old.hitpay_sent_at is not null then
    raise exception 'HITPAY_REFUND_LOCKED: HitPay is handling this refund';
  end if;
  new.hitpay_refund_id := old.hitpay_refund_id;
  new.hitpay_sent_at := old.hitpay_sent_at;
  new.hitpay_claimed_at := old.hitpay_claimed_at;
  new.hitpay_attempt := old.hitpay_attempt;
  new.hitpay_retry_at := old.hitpay_retry_at;
  return new;
end $$;
drop trigger if exists refund_hitpay_guard on public.refunds;
create trigger refund_hitpay_guard before insert or update on public.refunds
  for each row execute function public.refund_hitpay_guard();

-- Step 1: check the refund and lock it for a minute. No money moves.
create or replace function public.claim_hitpay_refund(p_refund_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_refund public.refunds%rowtype;
  v_payment public.payments%rowtype;
  v_used numeric;
  v_sent_before numeric;
begin
  perform pg_advisory_xact_lock(hashtextextended('krp_hitpay_refund', 0));
  select * into v_refund from public.refunds where id = p_refund_id for update;
  if not found then return jsonb_build_object('action', 'not_found'); end if;
  if v_refund.status = 'refunded' then
    return jsonb_build_object('action', 'already_refunded');
  end if;
  if v_refund.status not in ('awaiting_action', 'processing', 'failed') then
    return jsonb_build_object('action', 'not_allowed');
  end if;
  if v_refund.hitpay_claimed_at > clock_timestamp() - interval '1 minute' then
    return jsonb_build_object('action', 'in_progress');
  end if;

  -- An older refund may point to a failed attempt; then use the paid one.
  select p.* into v_payment from public.payments p
  where p.booking_id = v_refund.booking_id
    and p.payment_gateway = 'hitpay' and p.status = 'paid'
    and p.hitpay_payment_request_id is not null
    and (p.id = v_refund.payment_id or not exists (
      select 1 from public.payments own
      where own.id = v_refund.payment_id and own.status = 'paid'))
  order by (p.id = v_refund.payment_id) desc nulls last, p.paid_at desc
  limit 1;
  -- HitPay cannot refund DuitNow at all.
  if not found or v_payment.hitpay_payment_method is not distinct from 'duitnow' then
    return jsonb_build_object('action', 'not_hitpay');
  end if;

  -- The session must really be cancelled. Otherwise saving the result would fail
  -- after the money was sent.
  if v_refund.booking_item_id is not null and not exists (
    select 1 from public.booking_items i
    where i.id = v_refund.booking_item_id and i.booking_id = v_refund.booking_id
      and i.status in ('cancelled_by_management', 'refunded')
  ) then
    return jsonb_build_object('action', 'session_active');
  end if;

  -- Two unfinished refunds of one payment could be mistaken for each other.
  if exists (
    select 1 from public.refunds r
    where r.booking_id = v_refund.booking_id and r.id <> v_refund.id
      and r.status <> 'refunded'
      and (r.hitpay_sent_at is not null
           or r.hitpay_claimed_at > clock_timestamp() - interval '1 minute')
  ) then
    return jsonb_build_object('action', 'other_pending');
  end if;

  -- Everything paid back for this booking payment, by hand or through HitPay.
  select coalesce(sum(r.amount), 0),
         coalesce(sum(r.amount) filter (where r.hitpay_sent_at is not null), 0)
    into v_used, v_sent_before
  from public.refunds r
  where r.booking_id = v_refund.booking_id and r.id <> v_refund.id
    and r.status = 'refunded'
    and (r.payment_id = v_payment.id or r.payment_id is not distinct from v_refund.payment_id);
  if v_refund.amount is null or v_refund.amount <= 0
     or v_used + v_refund.amount > v_payment.amount then
    return jsonb_build_object('action', 'amount_exceeded');
  end if;

  update public.refunds set hitpay_claimed_at = clock_timestamp() where id = v_refund.id;
  return jsonb_build_object(
    'action', 'ready',
    'amount', v_refund.amount,
    'request_id', v_payment.hitpay_payment_request_id,
    'charge_id', v_payment.transaction_reference,
    'paid_at', v_payment.paid_at,
    'refunded_before', v_sent_before,
    'sent', v_refund.hitpay_sent_at is not null,
    'hitpay_refund_id', v_refund.hitpay_refund_id);
end $$;

-- Step 2: just before asking HitPay. From here it can no longer be paid by hand.
-- Returns the idempotency key, or null when someone else finished it first.
create or replace function public.send_hitpay_refund(p_refund_id uuid, p_admin_id uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare
  v_refund public.refunds%rowtype;
begin
  select * into v_refund from public.refunds where id = p_refund_id for update;
  if not found or v_refund.hitpay_claimed_at is null
     or v_refund.status not in ('awaiting_action', 'processing', 'failed') then
    return null;
  end if;
  if v_refund.hitpay_sent_at is null then
    update public.refunds set status = 'processing', processed_by = p_admin_id,
      hitpay_sent_at = clock_timestamp(), updated_at = now()
    where id = p_refund_id;
  end if;
  return p_refund_id || '-' || v_refund.hitpay_attempt;
end $$;

-- Step 3: save HitPay's answer.
--   refunded  HitPay confirmed it
--   waiting   no clear answer yet; check again later
--   rejected  HitPay said no, no money moved; retry or pay by hand
--   later     the payment is too new for HitPay; no money moved, try again later
--   released  HitPay could not be asked; nothing changed
create or replace function public.finish_hitpay_refund(
  p_refund_id uuid, p_admin_id uuid, p_outcome text,
  p_hitpay_refund_id text default null, p_note text default null
) returns text language plpgsql security definer set search_path = '' as $$
declare
  v_refund public.refunds%rowtype;
  v_new text;
begin
  select * into v_refund from public.refunds where id = p_refund_id for update;
  if not found then return 'not_found'; end if;
  if v_refund.status = 'refunded' then return 'refunded'; end if;

  if p_outcome = 'refunded' then
    update public.refunds set status = 'refunded', processed_by = p_admin_id,
      hitpay_refund_id = coalesce(p_hitpay_refund_id, hitpay_refund_id),
      hitpay_sent_at = coalesce(hitpay_sent_at, clock_timestamp()),
      hitpay_claimed_at = null, hitpay_retry_at = null, failure_reason = null, admin_note = null,
      manual_remark = 'Refunded through HitPay to the original payment method',
      completed_at = now(), updated_at = now()
    where id = p_refund_id;
    -- Same rule as a manual refund: end the booking only when nothing in it is
    -- still on and no other refund is waiting.
    update public.bookings b set status = 'Refunded'
    where b.id = v_refund.booking_id
      and lower(b.status) not like '%closed%' and lower(b.status) not like '%maintenance%'
      and not exists (select 1 from public.booking_items i
        where i.booking_id = b.id and i.status in ('confirmed', 'pending_payment'))
      and not exists (select 1 from public.refunds r
        where r.booking_id = b.id and r.status <> 'refunded');
  elsif p_outcome = 'rejected' then
    update public.refunds set status = 'failed', processed_by = p_admin_id,
      failure_reason = 'HitPay could not send this refund.', admin_note = left(p_note, 300),
      hitpay_refund_id = null, hitpay_sent_at = null, hitpay_claimed_at = null,
      hitpay_retry_at = null, hitpay_attempt = hitpay_attempt + 1, updated_at = now()
    where id = p_refund_id;
  elsif p_outcome = 'later' then
    -- Still coming, so the student is not told it failed.
    update public.refunds set admin_note = left(p_note, 300),
      hitpay_sent_at = null, hitpay_claimed_at = null,
      hitpay_retry_at = clock_timestamp() + interval '3 hours',
      hitpay_attempt = hitpay_attempt + 1, updated_at = now()
    where id = p_refund_id;
  elsif p_outcome in ('waiting', 'released') then
    update public.refunds set hitpay_claimed_at = null,
      hitpay_refund_id = coalesce(p_hitpay_refund_id, hitpay_refund_id)
    where id = p_refund_id;
  else
    raise exception 'INVALID_OUTCOME';
  end if;

  select status into v_new from public.refunds where id = p_refund_id;
  if p_outcome <> 'released' then
    insert into public.refund_events(refund_id, event_type, previous_status, new_status, note, performed_by)
    values (p_refund_id, 'status_updated', v_refund.status, v_new,
      left('HitPay: ' || p_outcome || coalesce(' ' || p_hitpay_refund_id, '')
        || coalesce('. ' || p_note, ''), 500), p_admin_id);
  end if;
  return v_new;
end $$;

revoke all on function public.refund_hitpay_guard() from public, anon, authenticated;
revoke all on function public.claim_hitpay_refund(uuid) from public, anon, authenticated;
revoke all on function public.send_hitpay_refund(uuid, uuid) from public, anon, authenticated;
revoke all on function public.finish_hitpay_refund(uuid, uuid, text, text, text) from public, anon, authenticated;
grant execute on function public.claim_hitpay_refund(uuid) to service_role;
grant execute on function public.send_hitpay_refund(uuid, uuid) to service_role;
grant execute on function public.finish_hitpay_refund(uuid, uuid, text, text, text) to service_role;

-- Tell the student when a refund is delayed, in the app's notification list.
create or replace function public.student_refund_delayed_alert()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.admin19_alerts(recipient, kind, source_id)
    select b.user_id, 'refund_delayed', new.id
    from public.bookings b join public.profiles p on p.id = b.user_id
    where b.id = new.booking_id and b.is_demo is not true and p.role = 'student'
    on conflict do nothing;
  return new;
exception when others then
  -- A missing notification must never undo a refund result.
  raise warning 'Refund delayed alert failed (%)', sqlstate;
  return new;
end $$;
revoke all on function public.student_refund_delayed_alert() from public, anon, authenticated;

do $$
declare
  v_kinds constant text := '''refund_cancelled'',''report_resolved'',''refund_completed'',''refund_delayed''';
  v_who text;
begin
  if to_regclass('public.admin19_alerts') is null then return; end if;
  alter table public.admin19_alerts drop constraint if exists admin19_alerts_kind_check;
  execute 'alter table public.admin19_alerts add constraint admin19_alerts_kind_check
    check (kind in (''report'',''booking'',' || v_kinds || '))';
  v_who := '(recipient = (select auth.uid()) and kind in (' || v_kinds
    || ') and not (select public.is_admin()))';
  execute 'alter policy student_refund_read on public.admin19_alerts using ' || v_who;
  execute 'alter policy student_refund_read_update on public.admin19_alerts using '
    || v_who || ' with check ' || v_who;
  drop trigger if exists student_refund_delayed_alert on public.refunds;
  create trigger student_refund_delayed_alert after update of status on public.refunds
    for each row when (old.status is distinct from new.status and new.status = 'failed')
    execute function public.student_refund_delayed_alert();
end $$;

commit;

notify pgrst, 'reload schema';
