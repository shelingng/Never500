// SCRUM-91: a student cancels their own unpaid booking (cancel_pending_booking.sql).
//   cd database/tests && npm install && npm run test:cancel
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { after, before, beforeEach, test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';

const id = (n) => `00000000-0000-0000-0000-${String(n).padStart(12, '0')}`;
const [ME, OTHER, BOOKING, ITEM, PAY] = [1, 2, 10, 11, 20].map(id);
let db;

before(async () => {
  db = new PGlite();
  await db.exec(`
    create role anon; create role authenticated;
    create schema auth;
    create function auth.uid() returns uuid language sql stable as
      $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
    create table public.bookings(id uuid primary key, user_id uuid, status text, updated_at timestamptz);
    create table public.booking_items(id uuid primary key, booking_id uuid, status text);
    create table public.payments(id uuid primary key, booking_id uuid, status text);
    grant usage on schema public, auth to authenticated;
    grant select on public.bookings, public.booking_items, public.payments to authenticated;
  `);
  const sql = await readFile(new URL('../cancel_pending_booking.sql', import.meta.url), 'utf8');
  await db.exec(sql);
  await db.exec(sql); // safe to run again
});
after(() => db.close());

beforeEach(async () => {
  await db.exec(`
    truncate public.bookings, public.booking_items, public.payments;
    insert into public.bookings values ('${BOOKING}', '${ME}', 'pending_payment', null);
    insert into public.booking_items values ('${ITEM}', '${BOOKING}', 'pending_payment');
    insert into public.payments values ('${PAY}', '${BOOKING}', 'pending');
  `);
});

async function cancelAs(user) {
  await db.exec(`set role authenticated; select set_config('request.jwt.claim.sub', '${user}', false);`);
  try {
    const { rows } = await db.query('select public.cancel_my_pending_booking($1) as r', [BOOKING]);
    return rows[0].r;
  } finally {
    await db.exec('reset role');
  }
}
const statuses = async () => (await db.query(`select
  (select status from public.bookings) b, (select status from public.booking_items) i,
  (select status from public.payments) p`)).rows[0];

test('the owner cancels and the slot is released', async () => {
  assert.equal(await cancelAs(ME), 'cancelled');
  assert.deepEqual(await statuses(), { b: 'cancelled', i: 'cancelled', p: 'cancelled' });
  assert.equal(await cancelAs(ME), 'cancelled'); // pressing twice is fine
});

test('nobody else can cancel it', async () => {
  assert.equal(await cancelAs(OTHER), 'not_found');
  assert.equal((await statuses()).b, 'pending_payment');
});

test('a paid booking is never cancelled', async () => {
  await db.exec(`update public.payments set status = 'paid'`);
  assert.equal(await cancelAs(ME), 'confirmed');
  await db.exec(`update public.bookings set status = 'confirmed'`);
  assert.equal(await cancelAs(ME), 'confirmed');
  assert.equal((await statuses()).i, 'pending_payment');
});

test('students still cannot update bookings directly', async () => {
  await db.exec(`set role authenticated`);
  await assert.rejects(db.exec(`update public.bookings set status = 'cancelled'`));
  await db.exec('reset role');
});
