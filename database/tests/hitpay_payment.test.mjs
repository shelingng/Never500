// Runs the real checkout and HitPay SQL in an in-memory PostgreSQL (PGlite).
// No real project or HitPay account is used.
//   cd database/tests && npm install && npm run test:hitpay
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { after, before, test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';

const file = (path) => readFile(new URL(path, import.meta.url), 'utf8');
const A = '00000000-0000-0000-0000-000000000001';
let db, day;

before(async () => {
  db = new PGlite();
  await db.exec(await file('./fixture.sql'));
  await db.exec(await file('../atomic_checkout.sql'));
  // Roles, columns and tables that exist on the hosted project but not in the fixture.
  await db.exec(`
    create role service_role bypassrls;
    create function auth.jwt() returns jsonb language sql stable as
      $$ select jsonb_build_object('role', nullif(current_setting('request.jwt.claim.role', true), '')) $$;
    grant usage on schema public, auth to service_role;
    grant all on all tables in schema public to service_role;
    alter table public.payments add column if not exists payment_method text not null default 'fpx',
      add column if not exists payment_gateway text, add column if not exists billplz_id text,
      add column if not exists transaction_reference text, add column if not exists paid_at timestamptz,
      add column if not exists created_at timestamptz default now(),
      add constraint payments_payment_method_allowed_check
        check (payment_method in ('fpx', 'touch_n_go_ewallet', 'cash'));
    create table public.refunds(id uuid primary key default gen_random_uuid(), refund_reference text,
      booking_id uuid, payment_id uuid, amount numeric, reason text, refund_method text,
      refund_channel text, status text, created_at timestamptz, updated_at timestamptz);
    -- As on a project that still has the old functions.
    create function public.confirm_billplz_payment(text, bigint, timestamptz, text) returns text
      language sql as $$ select 'old' $$;
    create function public.claim_billplz_payment(uuid, uuid) returns jsonb
      language sql as $$ select '{}'::jsonb $$;
  `);
  await db.exec(await file('../hitpay_payment.sql'));
  const sql = await file('../confirm_payment.sql');
  await db.exec(sql);
  await db.exec(sql); // safe to run again
  day = (await db.query(`select ((now() at time zone 'Asia/Kuala_Lumpur')::date + 1)::text d`)).rows[0].d;
});
after(() => db.close());

async function as(role, query, params = []) {
  await db.query(
    `select set_config('request.jwt.claim.sub', $1, false), set_config('request.jwt.claim.role', $2, false)`,
    [A, role],
  );
  await db.exec(`set role ${role}`);
  try {
    return (await db.query(query, params)).rows[0]?.r;
  } finally {
    await db.exec('reset role');
  }
}
const one = async (query, params) => (await db.query(query, params)).rows[0];
async function checkout(time) {
  await as('authenticated', 'select public.reserve_cart($1,$2,$3) r', [randomUUID(),
    JSON.stringify([{ facility_name: 'Badminton Court 01', date: day, start_times: [time] }]), 6]);
  const booking = await one(`select id, booking_reference from public.bookings
    where status = 'pending_payment' order by created_at desc, id limit 1`);
  const claim = await as('service_role', 'select public.claim_hitpay_checkout($1,$2) r', [A, booking.id]);
  assert.equal(claim.action, 'create');
  const request = `req-${time}`;
  assert.equal(await as('service_role', 'select public.link_hitpay_request($1,$2,$3,$4,$5,$6) r',
    [claim.payment_id, booking.booking_reference, request, 'https://checkout.sandbox.hit-pay.com/x', 6, 'MYR']), 'linked');
  const confirm = (amount = 6) => as('service_role',
    'select public.confirm_hitpay_payment($1,$2,$3,$4,now(),$5,$6) r',
    [request, amount, 'MYR', booking.booking_reference, 'pay-1', 'card']);
  const status = async () => (await one('select status from public.bookings where id=$1', [booking.id])).status;
  return { booking, request, confirm, status };
}

test('no Billplz function is left', async () => {
  const { n } = await one(`select count(*)::int n from pg_proc
    where proname like '%billplz%' or proname = 'payment_collector_conflict'`);
  assert.equal(n, 0);
});

test('a matching HitPay payment confirms once', async () => {
  const c = await checkout('17:00:00');
  assert.equal(await c.confirm(), 'confirmed');
  assert.equal(await c.confirm(), 'already_paid');
  assert.equal(await c.status(), 'confirmed');
});

test('a wrong amount is not confirmed', async () => {
  const c = await checkout('18:00:00');
  assert.equal(await c.confirm(1), 'amount_mismatch');
  assert.equal(await c.status(), 'pending_payment');
});

test('paying after cancelling opens a refund', async () => {
  const c = await checkout('19:00:00');
  await db.query(`update public.bookings set status='cancelled' where id=$1`, [c.booking.id]);
  await db.query(`update public.booking_items set status='cancelled' where booking_id=$1`, [c.booking.id]);
  await db.query(`update public.payments set status='cancelled' where booking_id=$1`, [c.booking.id]);
  assert.equal(await c.confirm(), 'refund_required');
  assert.equal(await c.status(), 'cancelled');
  assert.equal((await one('select count(*)::int n from public.refunds where booking_id=$1', [c.booking.id])).n, 1);
});

test('an expired hold is released, and paying late confirms if still free', async () => {
  const c = await checkout('20:00:00');
  await db.query(`update public.bookings set payment_deadline = now() - interval '1 minute' where id=$1`, [c.booking.id]);
  assert.ok(await as('service_role', 'select public.expire_unpaid_bookings() r') >= 1);
  assert.equal(await c.status(), 'expired');
  assert.equal(await c.confirm(), 'confirmed_late');
});

test('students cannot confirm a payment', async () => {
  await assert.rejects(as('authenticated',
    `select public.confirm_hitpay_payment('req-17:00:00',6,'MYR','x',now(),'p','card') r`), /permission denied/);
});
