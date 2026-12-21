// SCRUM-91: runs hitpay_refund.sql with the real refund triggers in an in-memory
// PostgreSQL (PGlite). No real project or HitPay account is used.
//   cd database/tests && npm install && npm run test:hitpay-refund
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { after, before, beforeEach, test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';

const file = (path) => readFile(new URL(path, import.meta.url), 'utf8');
const id = (n) => `00000000-0000-0000-0000-${String(n).padStart(12, '0')}`;
const [STUDENT, ADMIN, BOOKING, ITEM1, ITEM2, PAID, FAILED, R1, R2] =
  [1, 9, 10, 11, 12, 20, 21, 31, 32].map(id);
let db;

before(async () => {
  db = new PGlite();
  await db.exec(`
    create role anon; create role authenticated; create role service_role bypassrls;
    create schema auth; create schema checkout_private;
    create function auth.uid() returns uuid language sql stable as
      $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
    create table public.profiles(id uuid primary key, role text);
    create function public.is_admin() returns boolean language sql stable security definer as
      $$ select exists(select 1 from public.profiles where id = auth.uid() and role = 'admin') $$;
    create table public.bookings(id uuid primary key, user_id uuid, status text, is_demo boolean default false);
    create table public.admin19_alerts(recipient uuid, kind text, source_id uuid, unique(recipient, kind, source_id),
      constraint admin19_alerts_kind_check check (kind in ('report','booking','refund_cancelled')));
    alter table public.admin19_alerts enable row level security;
    create policy student_refund_read on public.admin19_alerts for select to authenticated using (false);
    create policy student_refund_read_update on public.admin19_alerts for update to authenticated using (false);
    grant select on public.admin19_alerts to authenticated;
    create table public.booking_items(id uuid primary key, booking_id uuid, status text);
    create table public.payments(id uuid primary key, booking_id uuid, amount numeric, status text,
      payment_gateway text, hitpay_payment_method text, hitpay_payment_request_id text, transaction_reference text, paid_at timestamptz);
    create table public.reports(user_id uuid, status text, admin_response text, reviewed_by uuid,
      reviewed_at timestamptz, related_booking_id uuid);
    create table public.refunds(id uuid primary key, booking_id uuid, booking_item_id uuid, payment_id uuid,
      amount numeric, status text, manual_remark text, failure_reason text, admin_note text, processed_by uuid,
      created_at timestamptz, updated_at timestamptz, initiated_at timestamptz, completed_at timestamptz);
    create table public.refund_events(refund_id uuid, event_type text, previous_status text,
      new_status text, note text, performed_by uuid);
    grant usage on schema public, auth to authenticated, service_role;
    grant all on public.refunds to authenticated;
    insert into public.profiles values ('${STUDENT}', 'student'), ('${ADMIN}', 'admin');
  `);
  await db.exec(await file('../../krp_play/database/flow_integrity.sql'));
  const sql = await file('../hitpay_refund.sql');
  await db.exec(sql);
  await db.exec(sql); // safe to run again
});
after(() => db.close());

// RM12 paid through HitPay for two sessions, both closed by KRP.
beforeEach(async () => {
  await db.exec(`
    truncate public.admin19_alerts, public.bookings, public.booking_items, public.payments, public.refunds, public.refund_events;
    insert into public.bookings values ('${BOOKING}', '${STUDENT}', 'cancelled_by_management');
    insert into public.booking_items values ('${ITEM1}', '${BOOKING}', 'cancelled_by_management'),
      ('${ITEM2}', '${BOOKING}', 'cancelled_by_management');
    insert into public.payments values
      ('${FAILED}', '${BOOKING}', 12, 'failed', 'hitpay', null, 'req-old', null, null),
      ('${PAID}', '${BOOKING}', 12, 'paid', 'hitpay', 'touch_n_go', 'req', 'ch', now());
    insert into public.refunds(id, booking_id, booking_item_id, payment_id, amount, status) values
      ('${R1}', '${BOOKING}', '${ITEM1}', '${PAID}', 6, 'awaiting_action'),
      ('${R2}', '${BOOKING}', '${ITEM2}', '${PAID}', 6, 'awaiting_action');
  `);
});

async function as(role, query, params = []) {
  await db.query(`select set_config('request.jwt.claim.sub', $1, false)`, [role === 'authenticated' ? ADMIN : '']);
  await db.exec(`set role ${role}`);
  try {
    return (await db.query(query, params)).rows[0]?.r;
  } finally {
    await db.exec('reset role');
  }
}
const claim = (r) => as('service_role', 'select public.claim_hitpay_refund($1) r', [r]);
const send = (r) => as('service_role', 'select public.send_hitpay_refund($1,$2) r', [r, ADMIN]);
const finish = (r, outcome, rf = null) =>
  as('service_role', 'select public.finish_hitpay_refund($1,$2,$3,$4,$5) r', [r, ADMIN, outcome, rf, 'note']);
const manual = (r, status = 'refunded') =>
  as('authenticated', `update public.refunds set status = $2, manual_remark = 'Cash' where id = $1 returning status r`, [r, status]);
const one = async (query) => (await db.query(query)).rows[0];
const refund = (r) => one(`select * from public.refunds where id = '${r}'`);
const bookingStatus = async () => (await one('select status from public.bookings')).status;

test('two sessions are refunded one by one, then the booking ends', async () => {
  const first = await claim(R1);
  assert.deepEqual([first.action, first.amount, first.request_id, first.charge_id, first.refunded_before],
    ['ready', 6, 'req', 'ch', 0]);
  assert.equal(await send(R1), `${R1}-1`);
  assert.equal(await finish(R1, 'refunded', 'rf1'), 'refunded');
  assert.equal(await bookingStatus(), 'cancelled_by_management');
  const saved = await refund(R1);
  assert.deepEqual([saved.hitpay_refund_id, saved.processed_by], ['rf1', ADMIN]);
  assert.equal((await one(`select status from public.booking_items where id = '${ITEM1}'`)).status, 'refunded');
  assert.equal((await one(`select count(*)::int n from public.refund_events where performed_by = '${ADMIN}'`)).n, 1);

  assert.equal((await claim(R2)).refunded_before, 6);
  await send(R2);
  await finish(R2, 'refunded', 'rf2');
  assert.equal(await bookingStatus(), 'Refunded');
  assert.equal((await claim(R2)).action, 'already_refunded');
});

test('a second click waits', async () => {
  await claim(R1);
  assert.equal((await claim(R1)).action, 'in_progress');
  assert.equal((await claim(R2)).action, 'other_pending');
});

test('while HitPay has not answered, it cannot also be paid by hand', async () => {
  await claim(R1);
  const key = await send(R1);
  assert.equal(await finish(R1, 'waiting'), 'processing');
  await assert.rejects(manual(R1), /HITPAY_REFUND_LOCKED/);
  assert.equal((await claim(R2)).action, 'other_pending');
  assert.equal((await claim(R1)).action, 'ready');
  assert.equal(await send(R1), key); // same key, so HitPay does not pay twice
});

test('after HitPay says no, it can be retried or paid by hand', async () => {
  await claim(R1);
  await send(R1);
  assert.equal(await finish(R1, 'rejected'), 'failed');
  assert.equal((await refund(R1)).admin_note, 'note');
  // The student is told once, and can read it.
  await db.query(`select set_config('request.jwt.claim.sub', $1, false)`, [STUDENT]);
  await db.exec('set role authenticated');
  const alerts = (await db.query('select kind, source_id from public.admin19_alerts')).rows;
  await db.exec('reset role');
  assert.deepEqual(alerts, [{ kind: 'refund_delayed', source_id: R1 }]);
  assert.equal((await claim(R1)).action, 'ready');
  assert.equal(await send(R1), `${R1}-2`);
  await finish(R1, 'rejected');
  assert.equal(await manual(R1), 'refunded');
});

test('a payment that is too new stays coming and is tried again', async () => {
  await claim(R1);
  await send(R1);
  assert.equal(await finish(R1, 'later'), 'processing');
  const saved = await refund(R1);
  assert.equal(saved.hitpay_sent_at, null);
  assert.ok(saved.hitpay_retry_at > new Date());
  assert.equal((await one('select count(*)::int n from public.admin19_alerts')).n, 0);
  assert.equal((await claim(R1)).action, 'ready');
  assert.equal(await send(R1), `${R1}-2`);
});

test('manual refunds still work, and HitPay then refuses that refund', async () => {
  assert.equal(await manual(R1, 'failed'), 'failed');
  await claim(R1);
  assert.equal(await manual(R1), 'refunded'); // recorded before HitPay was asked
  assert.equal(await send(R1), null);
  await finish(R1, 'released');
  assert.equal((await claim(R1)).action, 'already_refunded');
  // Money paid by hand counts towards the limit, but not as a HitPay refund.
  await db.exec(`update public.refunds set amount = 7 where id = '${R2}'`);
  assert.equal((await claim(R2)).action, 'amount_exceeded');
  await db.exec(`update public.refunds set amount = 6 where id = '${R2}'`);
  assert.equal((await claim(R2)).refunded_before, 0);
});

test('only a paid HitPay payment of a cancelled session qualifies', async () => {
  await db.exec(`update public.refunds set payment_id = '${FAILED}' where id = '${R1}'`);
  assert.equal((await claim(R1)).charge_id, 'ch'); // uses the paid one
  await finish(R1, 'released');
  await db.exec(`update public.booking_items set status = 'confirmed' where id = '${ITEM1}'`);
  assert.equal((await claim(R1)).action, 'session_active');
  await db.exec(`update public.payments set hitpay_payment_method = 'duitnow' where id = '${PAID}';
    update public.booking_items set status = 'cancelled_by_management'`);
  assert.equal((await claim(R1)).action, 'not_hitpay');
  await db.exec(`update public.payments set hitpay_payment_method = 'card', payment_gateway = 'billplz' where id = '${PAID}'`);
  assert.equal((await claim(R1)).action, 'not_hitpay');
});

test('the app cannot call the functions or fake a HitPay refund', async () => {
  await assert.rejects(as('authenticated', 'select public.claim_hitpay_refund($1) r', [R1]), /permission denied/);
  await as('authenticated', `update public.refunds set hitpay_refund_id = 'fake', hitpay_sent_at = now() where id = $1`, [R1]);
  const saved = await refund(R1);
  assert.deepEqual([saved.hitpay_refund_id, saved.hitpay_sent_at], [null, null]);
});
