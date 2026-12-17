// HitPay sandbox helpers for the background job.
// Paying and the signed webhook live in supabase/functions; this only catches
// payments whose webhook was lost, and closes checkouts nobody should pay.
const SANDBOX_API = 'https://api.sandbox.hit-pay.com/v1'; // sandbox only: no real money
const NOT_PAID = ['failed', 'expired', 'canceled', 'inactive'];

async function hitpayRequest(method, requestId) {
  const response = await fetch(`${SANDBOX_API}/payment-requests/${encodeURIComponent(requestId)}`, {
    method,
    headers: { 'X-BUSINESS-API-KEY': process.env.HITPAY_API_KEY },
    signal: AbortSignal.timeout(15000),
  });
  if (!response.ok) throw new Error(`HitPay ${method} returned ${response.status}`);
  return method === 'GET' ? response.json() : null;
}

async function callRpc(supabase, name, args) {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw new Error(error.message);
  return data;
}

// Ask HitPay about one saved payment. The app's word is never used.
// confirm_hitpay_payment checks amount, currency and reference again.
async function reconcilePayment(supabase, payment, request = hitpayRequest) {
  const requestId = payment.hitpay_payment_request_id;
  const remote = await request('GET', requestId);
  if (remote.id !== requestId) throw new Error('HitPay returned another payment request');

  if (remote.status === 'completed') {
    const charges = remote.payments || [];
    const charge = charges.find((c) => ['succeeded', 'completed', 'paid'].includes(String(c.status).toLowerCase()));
    if (charges.length && !charge) return 'pending';
    return callRpc(supabase, 'confirm_hitpay_payment', {
      p_request_id: requestId,
      p_amount: Number(charge?.amount ?? remote.amount),
      p_currency: charge?.currency ?? remote.currency,
      p_reference: remote.reference_number,
      p_paid_at: charge?.updated_at || new Date().toISOString(),
      p_transaction_ref: charge?.id || requestId,
      p_payment_method: charge?.payment_type || null,
    });
  }

  const unpaid = NOT_PAID.includes(remote.status);
  const holdIsOver = payment.bookings?.status !== 'pending_payment';
  if (!unpaid && !(remote.status === 'pending' && holdIsOver)) return 'pending';
  // The hold is gone: close the checkout so nobody can pay for it late.
  if (!unpaid) await request('DELETE', requestId);
  await callRpc(supabase, 'record_hitpay_failure', { p_request_id: requestId });
  return unpaid ? remote.status : 'closed';
}

module.exports = { hitpayRequest, reconcilePayment };
