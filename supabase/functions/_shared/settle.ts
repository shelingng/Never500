import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
import {
  actualPaymentMethod,
  checkoutHostname,
  currencyIsMyr,
  HitPayError,
  hitpayRequest,
  isSandboxCheckoutUrl,
  logHitPayCheck,
  succeededCharge,
  toCents,
} from "./hitpay.ts";

// Re-read the payment request from HitPay Sandbox, then confirm only when the
// id, amount, currency, reference and successful status all match the booking.
export async function settleHitPayRequest(
  supabase: SupabaseClient,
  requestId: string,
  paymentId: string | null = null,
): Promise<string> {
  const remote = await hitpayRequest(`/payment-requests/${encodeURIComponent(requestId)}`);
  if (remote.id !== requestId) return "unknown_request";
  const reference = typeof remote.reference_number === "string" ? remote.reference_number : "";
  const requestCents = toCents(remote.amount);
  if (!reference || requestCents == null || !currencyIsMyr(remote.currency)) {
    const reason = !reference ? "reference" : requestCents == null ? "amount" : "currency";
    logHitPayCheck({
      reason,
      requestId,
      status: typeof remote.status === "string" ? remote.status : null,
      host: checkoutHostname(remote.url),
    });
    if (paymentId) {
      await supabase.rpc("mark_hitpay_review", {
        p_payment_id: paymentId,
        p_request_id: requestId,
      });
    }
    return "reference_mismatch";
  }

  if (
    remote.status === "failed" || remote.status === "expired" ||
    remote.status === "canceled" || remote.status === "inactive"
  ) {
    const failedUrl = isSandboxCheckoutUrl(remote.url) ? remote.url : null;
    const { error: linkError } = await supabase.rpc("link_hitpay_request", {
      p_payment_id: paymentId,
      p_reference: reference,
      p_request_id: requestId,
      p_url: failedUrl,
      p_amount: Number(requestCents) / 100,
      p_currency: "MYR",
      p_status: "failed",
    });
    if (linkError) throw new Error(linkError.message);
    await supabase.rpc("record_hitpay_failure", { p_request_id: requestId });
    return String(remote.status);
  }
  if (remote.status !== "completed") return "pending";

  const charge = succeededCharge(remote);
  const chargeId = typeof charge?.id === "string" ? charge.id.trim() : "";
  // A request marked completed alone is insufficient for this app: wait for
  // a distinct, successful charge before changing the booking or alerting admins.
  if (!charge || !chargeId || chargeId === requestId) return "pending";
  const paidCents = toCents(charge.amount);
  const paidCurrency = charge.currency ?? remote.currency;
  if (paidCents == null || paidCents !== requestCents || !currencyIsMyr(paidCurrency)) {
    logHitPayCheck({
      reason: currencyIsMyr(paidCurrency) ? "amount" : "currency",
      requestId,
      status: typeof remote.status === "string" ? remote.status : null,
      host: checkoutHostname(remote.url),
    });
    if (paymentId) {
      await supabase.rpc("mark_hitpay_review", {
        p_payment_id: paymentId,
        p_request_id: requestId,
      });
    }
    return "amount_mismatch";
  }

  const url = isSandboxCheckoutUrl(remote.url) ? remote.url : null;
  const { data: linked, error: linkError } = await supabase.rpc("link_hitpay_request", {
    p_payment_id: paymentId,
    p_reference: reference,
    p_request_id: requestId,
    p_url: url,
    p_amount: Number(requestCents) / 100,
    p_currency: "MYR",
    p_status: "pending",
  });
  if (linkError) throw new Error(linkError.message);
  if (linked !== "linked") {
    logHitPayCheck({
      reason: "link_failed",
      requestId,
      status: typeof remote.status === "string" ? remote.status : null,
      host: checkoutHostname(remote.url),
    });
    if (paymentId && linked !== "unknown_request") {
      await supabase.rpc("mark_hitpay_review", {
        p_payment_id: paymentId,
        p_request_id: requestId,
      });
    }
    return String(linked ?? "rejected");
  }

  // Use a provider timestamp only when it includes an explicit timezone
  // and isn't in the future. Otherwise record the server verification time.
  const providerTime = typeof charge.updated_at === "string" &&
      /(?:Z|[+-]\d{2}:?\d{2})$/i.test(charge.updated_at)
    ? Date.parse(charge.updated_at) : NaN;
  const now = Date.now();
  const paidAt = new Date(Number.isFinite(providerTime) && providerTime <= now
    ? providerTime : now).toISOString();
  const { data: result, error } = await supabase.rpc("confirm_hitpay_payment", {
    p_request_id: requestId,
    p_amount: Number(paidCents) / 100,
    p_currency: "MYR",
    p_reference: reference,
    p_paid_at: paidAt,
    p_transaction_ref: chargeId,
    p_payment_method: actualPaymentMethod(charge),
  });
  if (error) throw new Error(error.message);
  return String(result ?? "unknown_request");
}

export function bookingStatusFor(outcome: string, current: string): string {
  if (outcome === "confirmed" || outcome === "confirmed_late" || outcome === "already_paid") {
    return "confirmed";
  }
  if (outcome === "refund_required") return "expired";
  return current;
}
