const test = require('node:test');
const assert = require('node:assert/strict');
const { reconcilePayment } = require('../hitpay');

function setup(remote, bookingStatus = 'pending_payment') {
  const calls = [];
  const supabase = {
    rpc: async (name, args) => { calls.push([name, args]); return { data: 'confirmed', error: null }; },
  };
  const request = async (method, id) => { calls.push([method, id]); return { id: 'r1', ...remote }; };
  const payment = { hitpay_payment_request_id: 'r1', bookings: { status: bookingStatus } };
  return { calls, run: () => reconcilePayment(supabase, payment, request) };
}

test('a paid checkout with a lost webhook is confirmed from HitPay', async () => {
  const { calls, run } = setup({
    status: 'completed', amount: '6.00', currency: 'myr', reference_number: 'KRP-1',
    payments: [{ id: 'c1', status: 'succeeded', amount: '6.00', currency: 'myr', payment_type: 'card', updated_at: '2026-12-17T00:00:00Z' }],
  });
  assert.equal(await run(), 'confirmed');
  assert.deepEqual(calls[1], ['confirm_hitpay_payment', {
    p_request_id: 'r1', p_amount: 6, p_currency: 'myr', p_reference: 'KRP-1',
    p_paid_at: '2026-12-17T00:00:00Z', p_transaction_ref: 'c1', p_payment_method: 'card',
  }]);
});

test('an unpaid checkout is left alone while the hold is active', async () => {
  const { calls, run } = setup({ status: 'pending' });
  assert.equal(await run(), 'pending');
  assert.equal(calls.length, 1);
});

test('an unpaid checkout is closed after the hold ends', async () => {
  const { calls, run } = setup({ status: 'pending' }, 'expired');
  assert.equal(await run(), 'closed');
  assert.deepEqual(calls.map((c) => c[0]), ['GET', 'DELETE', 'record_hitpay_failure']);
});

test('a failed checkout is recorded without confirming anything', async () => {
  const { calls, run } = setup({ status: 'failed' });
  assert.equal(await run(), 'failed');
  assert.deepEqual(calls.map((c) => c[0]), ['GET', 'record_hitpay_failure']);
});

test('a reply about another payment is rejected', async () => {
  const { run } = setup({ id: 'other', status: 'completed' });
  await assert.rejects(run, /another payment request/);
});
