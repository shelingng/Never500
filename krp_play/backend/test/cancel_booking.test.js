const test = require('node:test');
const assert = require('node:assert/strict');
const { cancelPendingBooking, cancelBlockReason } = require('../cancel_booking');

// Small in-memory stand-in for the Supabase query builder.
function fakeSupabase(db, { before = {}, failOnce = {} } = {}) {
  return {
    from(table) {
      const filters = [];
      let patch = null;
      let single = false;
      const query = {
        update(values) { patch = values; return query; },
        select() { return query; },
        eq(column, value) { filters.push([column, value]); return query; },
        single() { single = true; return query; },
        then(resolve, reject) {
          return Promise.resolve().then(() => {
            if (patch && before[table]) { before[table](); delete before[table]; }
            if (patch && failOnce[table]) {
              delete failOnce[table];
              return { data: null, error: { message: 'offline' } };
            }
            const rows = db[table].filter((r) => filters.every(([c, v]) => r[c] === v));
            if (patch) rows.forEach((r) => Object.assign(r, patch));
            const copy = rows.map((r) => ({ ...r }));
            return { data: single ? copy[0] : copy, error: null };
          }).then(resolve, reject);
        },
      };
      return query;
    },
  };
}
const makeDb = () => ({
  bookings: [{ id: 'b1', user_id: 'u1', status: 'pending_payment' }],
  booking_items: [
    { booking_id: 'b1', status: 'pending_payment' },
    { booking_id: 'b1', status: 'pending_payment' },
    { booking_id: 'other', status: 'pending_payment' },
  ],
  payments: [{ booking_id: 'b1', status: 'pending' }],
});
const statuses = (rows) => rows.map((r) => r.status);

test('cancelling releases every session of this booking only', async () => {
  const db = makeDb();
  assert.equal(await cancelPendingBooking(fakeSupabase(db), 'b1', 'u1'), 'cancelled');
  assert.equal(db.bookings[0].status, 'cancelled');
  assert.deepEqual(statuses(db.booking_items), ['cancelled', 'cancelled', 'pending_payment']);
  assert.equal(db.payments[0].status, 'cancelled');
});

test('payment confirmed during cancellation keeps the paid sessions', async () => {
  const db = makeDb();
  const confirm = () => {
    db.bookings[0].status = 'confirmed';
    db.booking_items[0].status = db.booking_items[1].status = 'confirmed';
    db.payments[0].status = 'paid';
  };
  const supabase = fakeSupabase(db, { before: { bookings: confirm } });
  assert.equal(await cancelPendingBooking(supabase, 'b1', 'u1'), 'confirmed');
  assert.equal(db.bookings[0].status, 'confirmed');
  assert.deepEqual(statuses(db.booking_items), ['confirmed', 'confirmed', 'pending_payment']);
  assert.equal(db.payments[0].status, 'paid');
});

test('a failed release is reported and a retry finishes it', async () => {
  const db = makeDb();
  const supabase = fakeSupabase(db, { failOnce: { booking_items: true } });
  await assert.rejects(cancelPendingBooking(supabase, 'b1', 'u1'), /Could not release sessions/);
  assert.equal(await cancelPendingBooking(supabase, 'b1', 'u1'), 'cancelled');
  assert.deepEqual(statuses(db.booking_items), ['cancelled', 'cancelled', 'pending_payment']);
});

test("another student's booking is never changed", async () => {
  const db = makeDb();
  await assert.rejects(cancelPendingBooking(fakeSupabase(db), 'b1', 'u2'));
  assert.deepEqual(db, makeDb());
});

test('only an unpaid booking may be cancelled', () => {
  for (const outcome of [null, 'pending', 'failed', 'expired', 'canceled']) {
    assert.equal(cancelBlockReason({ bookingStatus: 'pending_payment', outcome }), null);
  }
  assert.match(cancelBlockReason({ bookingStatus: 'confirmed', outcome: 'confirmed' }), /already paid/);
  assert.match(cancelBlockReason({ bookingStatus: 'expired', outcome: 'refund_required' }), /refund/);
  assert.match(cancelBlockReason({ bookingStatus: 'pending_payment', outcome: 'amount_mismatch' }), /contact KRP/);
});
