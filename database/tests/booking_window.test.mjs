// Booking window: tomorrow up to 7 days ahead (booking_window.sql).
//   cd database/tests && npm install && npm run test:booking-window
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { after, before, test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';

let db;
before(async () => {
  db = new PGlite();
  await db.exec(`
    create role anon; create role authenticated;
    create schema checkout_private;
    -- Stand-in for the real checkout, which is tested in checkout.test.mjs.
    create function checkout_private.reserve_cart(uuid, jsonb, numeric)
      returns jsonb language sql as $$ select '{"status":"pending_payment"}'::jsonb $$;
  `);
  const sql = await readFile(new URL('../booking_window.sql', import.meta.url), 'utf8');
  await db.exec(sql);
  await db.exec(sql); // safe to run again
});
after(() => db.close());

async function reserve(daysFromToday) {
  const { rows } = await db.query(
    `select public.reserve_cart(gen_random_uuid(), jsonb_build_array(jsonb_build_object(
       'facility_name', 'Badminton Court 1', 'start_times', jsonb_build_array('21:00:00'),
       'date', ((now() at time zone 'Asia/Kuala_Lumpur')::date + $1::int)::text)), 6) r`,
    [daysFromToday],
  );
  return rows[0].r;
}

test('tomorrow up to 7 days ahead can be booked', async () => {
  for (const d of [1, 4, 7]) assert.equal((await reserve(d)).status, 'pending_payment');
});

test('today, the past and 8+ days ahead are refused', async () => {
  for (const d of [0, -1, 8, 30]) await assert.rejects(reserve(d), /INVALID_DATE/);
});
