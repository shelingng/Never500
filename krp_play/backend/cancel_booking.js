// Cancel an unpaid booking without ever releasing the sessions of a paid one.
// A HitPay webhook can confirm the booking while we are cancelling it, so the
// conditional update below decides the winner, not the status read earlier.
// Returns the booking's real status: 'cancelled' only if its sessions are released.
async function cancelPendingBooking(supabase, bookingId, userId) {
  const { data: changed, error } = await supabase.from('bookings')
    .update({ status: 'cancelled', updated_at: new Date().toISOString() })
    .eq('id', bookingId).eq('user_id', userId).eq('status', 'pending_payment')
    .select('id');
  if (error) throw new Error(`Could not cancel booking: ${error.message}`);

  if (!changed.length) {
    // Someone else changed it first (paid, expired or already cancelled).
    const { data: current, error: readError } = await supabase.from('bookings')
      .select('status').eq('id', bookingId).eq('user_id', userId).single();
    if (readError) throw new Error(`Could not read booking: ${readError.message}`);
    if (current.status !== 'cancelled') return current.status;
  }

  // Safe to repeat: a retry finishes the release if an earlier attempt failed here.
  const { error: itemsError } = await supabase.from('booking_items')
    .update({ status: 'cancelled' })
    .eq('booking_id', bookingId).eq('status', 'pending_payment');
  if (itemsError) throw new Error(`Could not release sessions: ${itemsError.message}`);

  const { error: paymentsError } = await supabase.from('payments')
    .update({ status: 'cancelled' })
    .eq('booking_id', bookingId).eq('status', 'pending');
  if (paymentsError) throw new Error(`Could not cancel payment: ${paymentsError.message}`);
  return 'cancelled';
}

// Why this booking must not be cancelled, from the hitpay-payment-status reply.
// null means nothing was paid, so cancelling is safe.
function cancelBlockReason({ bookingStatus, outcome }) {
  if (bookingStatus === 'confirmed') return 'This booking is already paid and confirmed.';
  if (outcome === 'refund_required') {
    return 'Payment was received but the booking could not be kept. A refund has been opened.';
  }
  if (outcome && !['pending', 'failed', 'expired', 'canceled', 'inactive'].includes(outcome)) {
    return 'Payment was received but needs checking. Please contact KRP.';
  }
  return null;
}
module.exports = { cancelPendingBooking, cancelBlockReason };
