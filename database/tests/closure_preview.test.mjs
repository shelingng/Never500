// SCRUM-51: runs the real checkout and closure SQL in an in-memory PostgreSQL
// (PGlite). No real project is used.
//   cd database/tests && npm install && npm run test:closure
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { after, before, test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';

const file = (path) => readFile(new URL(path, import.meta.url), 'utf8');
const A = '00000000-0000-0000-0000-000000000001';
const B = '00000000-0000-0000-0000-000000000002';
const ADMIN = '00000000-0000-0000-0000-000000000009';
const COURT = '10000000-0000-0000-0000-000000000001';
let db, day;

before(async () => {
  db = new PGlite();
  await db.exec(await file('./fixture.sql'));
  await db.exec(await file('../atomic_checkout.sql'));
  // Columns and tables that exist on the hosted project but not in the fixture.
  await db.exec(`
    create or replace function public.is_admin() returns boolean language sql stable security definer as
      $$ select exists(select 1 from public.profiles where id = auth.uid() and role = 'admin') $$;
    alter table public.bookings add column if not exists facility_name text,
      add column if not exists booking_date date, add column if not exists start_time time,
      add column if not exists customer_name text, add column if not exists customer_matric_number text;
    alter table public.time_slots add column if not exists locked_reason text,
      add column if not exists locked_at timestamptz, add column if not exists locked_by uuid;
    alter table public.payments add column if not exists paid_at timestamptz,
      add column if not exists created_at timestamptz default now();
    create table public.refunds(id uuid primary key default gen_random_uuid(), refund_reference text,
      booking_id uuid, booking_item_id uuid, payment_id uuid, amount numeric, reason text,
      refund_method text, refund_channel text, status text);
    create table public.refund_events(refund_id uuid, event_type text, new_status text,
      note text, performed_by uuid);
    insert into public.profiles values ('${ADMIN}', 'Admin', '', '', 'admin', null);
  `);
  await db.exec(await file('../../krp_play/database/admin_session_closure.sql'));
  const sql = await file('../closure_preview.sql');
  await db.exec(sql);
  await db.exec(sql); // safe to run again
  day = (await db.query(`select ((now() at time zone 'Asia/Kuala_Lumpur')::date + 1)::text d`)).rows[0].d;
});
after(() => db.close());

async function as(user, query, params = []) {
  await db.exec(`set role ${user ? 'authenticated' : 'anon'}`);
  await db.query(`select set_config('request.jwt.claim.sub', $1, false)`, [user ?? '']);
  try {
    return (await db.query(query, params)).rows;
  } finally {
    await db.exec('reset role');
  }
}
const reserve = async (user, times, total) =>
  (await as(user, 'select public.reserve_cart($1,$2,$3) r', [randomUUID(),
    JSON.stringify([{ facility_name: 'Badminton Court 01', date: day, start_times: times }]), total]))[0].r;
// Stands in for the payment backend.
const pay = async (id) => {
  await db.query(`update public.bookings set status = 'confirmed' where id = $1`, [id]);
  await db.query(`update public.booking_items set status = 'confirmed' where booking_id = $1`, [id]);
  await db.query(`insert into public.payments(booking_id, amount, status, paid_at)
    select id, total_amount, 'paid', now() from public.bookings where id = $1`, [id]);
};
const preview = async (user, times) =>
  (await as(user, 'select public.preview_session_closure($1,$2,$3::time[]) r', [COURT, day, times]))[0].r;
const close = async (user, times, seen, reason = 'Maintenance') =>
  (await as(user, 'select public.close_previewed_sessions($1,$2,$3::time[],$4,$5::uuid[]) r',
    [COURT, day, times, reason, seen]))[0].r;
const ids = (p) => p.affected.map((a) => a.item_id);
let order;

test('the preview shows who is affected and the refund, and changes nothing', async () => {
  order = await reserve(A, ['17:00:00', '18:00:00'], 12);
  await pay(order.id);
  const p = await preview(ADMIN, ['18:00:00']);
  assert.equal(p.affected.length, 1);
  assert.equal(p.affected[0].student_name, 'A');
  assert.equal(p.affected[0].matric_number, 'A1');
  assert.equal(Number(p.refund_total), 6, 'only the selected session');
  assert.equal((await preview(ADMIN, ['21:00:00'])).affected.length, 0);
  assert.equal((await db.query('select * from public.refunds')).rows.length, 0);
});

test('only an admin can preview, close or read the closure records', async () => {
  for (const user of [A, null]) {
    await assert.rejects(preview(user, ['18:00:00']), /Admin access|permission denied/);
    await assert.rejects(close(user, ['18:00:00'], []), /Admin access|permission denied/);
  }
});

test('a payment in progress is shown and blocks closing', async () => {
  const held = await reserve(B, ['21:00:00'], 8);
  const p = await preview(ADMIN, ['21:00:00']);
  assert.equal(p.pending_holds, 1);
  assert.equal(p.affected.length, 0);
  await assert.rejects(close(ADMIN, ['21:00:00'], []), /ACTIVE_PAYMENT_HOLD/);
  // It is paid after the admin looked: the old preview must not be used.
  await pay(held.id);
  await assert.rejects(close(ADMIN, ['21:00:00'], []), /CLOSURE_PREVIEW_CHANGED/);
  assert.equal((await db.query('select * from public.refunds')).rows.length, 0);
});

test('closing refunds only that session and records who, when and why', async () => {
  const p = await preview(ADMIN, ['18:00:00']);
  const result = await close(ADMIN, ['18:00:00'], ids(p), ' Broken lights ');
  assert.equal(result.refunds_created, 1);
  const [log] = await as(ADMIN, 'select * from public.session_closures');
  assert.equal(log.closed_by, ADMIN);
  assert.equal(log.reason, 'Broken lights');
  assert.ok(log.closed_at);
  assert.equal(log.bookings_affected, 1);
  assert.equal(Number(log.refund_total), 6);
  assert.equal((await as(A, 'select * from public.session_closures')).length, 0);
});

test('the student sees the change in their own booking', async () => {
  const items = await as(A, `select s.start_time, i.status from public.booking_items i
    join public.time_slots s on s.id = i.time_slot_id where i.booking_id = $1 order by 1`, [order.id]);
  assert.deepEqual(items.map((i) => i.status), ['confirmed', 'cancelled_by_management']);
});

test('a closed session rejects a new checkout, and reopening keeps the record', async () => {
  await assert.rejects(reserve(B, ['18:00:00'], 8), /SLOT_UNAVAILABLE/);
  await as(ADMIN, 'select public.admin_set_session_closure($1,$2,$3::time[],false,$4)',
    [COURT, day, ['18:00:00'], '']);
  await reserve(B, ['18:00:00'], 8);
  assert.equal((await as(ADMIN, 'select * from public.session_closures')).length, 1);
});
