import { HitPayError, isRecord, toCents } from "./hitpay.ts";

type JsonRecord = Record<string, unknown>;
export type Rpc = (name: string, args: JsonRecord) => Promise<unknown>;
export type HitPayCall = (path: string, init?: RequestInit) => Promise<JsonRecord>;
export type RefundReply = { status: number; body: JsonRecord };

const reply = (status: number, body: JsonRecord): RefundReply => ({ status, body });

const refused: Record<string, [number, string]> = {
  not_found: [404, "Refund not found."],
  not_allowed: [409, "This refund cannot be sent."],
  in_progress: [409, "This refund is already being sent. Wait a minute, then try again."],
  not_hitpay: [409, "HitPay cannot refund this payment. Refund it by hand instead."],
  session_active: [409, "This session is still booked, so it cannot be refunded."],
  other_pending: [409, "Another refund for this booking is waiting for HitPay. Check that one first."],
  amount_exceeded: [409, "This refund is more than what is left of the payment."],
};

const paidStatuses = ["succeeded", "succeeded_manually", "partially_refunded", "refunded"];

// The payment inside the HitPay payment request, with what was refunded so far.
function findCharge(remote: JsonRecord, requestId: string, chargeId: unknown): JsonRecord | null {
  const paid = (Array.isArray(remote.payments) ? remote.payments : [])
    .filter(isRecord)
    .filter((p) => paidStatuses.includes(String(p.status).toLowerCase()));
  const exact = paid.find((p) => p.id === chargeId);
  if (exact) return exact;
  // When HitPay gave no payment id, the request id was saved instead.
  return chargeId === requestId && paid.length === 1 ? paid[0] : null;
}

const finished = ["succeeded", "completed", "refunded"];

// HitPay only refunds a payment after confirming it, usually within a day or so.
// It uses one message for that and for methods it can never refund, so after
// four days it counts as a real no.
const tooNew = (note: string, paidAt: unknown) =>
  /not been confirmed yet/i.test(note) &&
  Date.now() - Date.parse(String(paidAt)) < 4 * 24 * 60 * 60 * 1000;

// HitPay clearly said no. Anything else may still have moved money.
const isRejection = (error: unknown): error is HitPayError =>
  error instanceof HitPayError && !error.ambiguous &&
  [400, 401, 403, 404, 422].includes(error.status);

export async function sendHitPayRefund(
  rpc: Rpc,
  hitpay: HitPayCall,
  refundId: string,
  adminId: string,
): Promise<RefundReply> {
  const claim = await rpc("claim_hitpay_refund", { p_refund_id: refundId });
  if (!isRecord(claim)) throw new Error("claim_hitpay_refund returned no result.");
  const action = String(claim.action);
  if (action === "already_refunded") return reply(200, { status: "refunded" });
  if (action !== "ready") {
    const [status, error] = refused[action] ?? [409, "This refund cannot be sent."];
    return reply(status, { error });
  }

  const finish = (outcome: string, id: unknown = null, note: string | null = null) =>
    rpc("finish_hitpay_refund", {
      p_refund_id: refundId,
      p_admin_id: adminId,
      p_outcome: outcome,
      p_hitpay_refund_id: typeof id === "string" ? id : null,
      p_note: note,
    });
  const done = async (id: unknown, note: string | null = null) => {
    await finish("refunded", id, note);
    return reply(200, { status: "refunded" });
  };
  const waiting = async (id: unknown, note: string) => {
    await finish("waiting", id, note);
    return reply(202, { status: "processing" });
  };
  const rejected = async (id: unknown, note: string) => {
    await finish("rejected", id, note);
    return reply(502, { error: `HitPay did not send the refund: ${note}` });
  };

  // HitPay can never send this one. The admin may refund by hand, unless an
  // earlier try could still have gone through.
  const impossible = async (note: string) => {
    await finish(claim.sent === true ? "released" : "rejected", null, note);
    return reply(409, { error: `${note} Check the HitPay dashboard.` });
  };

  const cents = toCents(claim.amount);
  const before = toCents(claim.refunded_before);
  const requestId = String(claim.request_id);

  // What HitPay's own payment record says was refunded beyond what we saved.
  const readCharge = async () => {
    const remote = await hitpay(`/payment-requests/${encodeURIComponent(requestId)}`);
    const charge = findCharge(remote, requestId, claim.charge_id);
    const refunded = charge ? toCents(charge.refunded_amount ?? 0) : null;
    return {
      charge,
      unrecorded: refunded == null || before == null ? null : refunded - before,
    };
  };
  // HitPay accepted the refund. Its status word is not always "succeeded", so the
  // payment record decides when the word is unclear.
  const settle = async (reported: JsonRecord) => {
    const status = String(reported.status).toLowerCase();
    if (finished.includes(status)) return await done(reported.id);
    if (["failed", "canceled", "cancelled"].includes(status)) {
      return await rejected(null, `status ${status}`);
    }
    try {
      const { unrecorded } = await readCharge();
      if (cents != null && unrecorded != null && unrecorded >= cents) {
        return await done(reported.id, `status ${status}`);
      }
    } catch {
      // Checked again later.
    }
    return await waiting(reported.id, `status ${status}`);
  };
  let charge: JsonRecord | null;
  try {
    if (cents == null || before == null) throw new Error("Invalid saved amount.");

    // HitPay accepted it earlier without finishing it: ask about that refund.
    if (typeof claim.hitpay_refund_id === "string") {
      return await settle({
        ...await hitpay(`/refund/${encodeURIComponent(claim.hitpay_refund_id)}`),
        id: claim.hitpay_refund_id,
      });
    }

    // Ask HitPay what was refunded already, so a lost answer or a refund made in
    // the HitPay dashboard is recorded instead of being paid twice.
    const found = await readCharge();
    charge = found.charge;
    const unrecorded = found.unrecorded;
    if (!charge || typeof charge.id !== "string" || unrecorded == null) {
      return await impossible("HitPay does not show this payment as paid.");
    }
    if (unrecorded >= cents) return await done(null, "already refunded at HitPay");
    if (unrecorded !== 0n) {
      return await impossible("HitPay shows a different refunded amount for this payment.");
    }
  } catch (error) {
    await finish("released");
    throw error;
  }

  const key = await rpc("send_hitpay_refund", { p_refund_id: refundId, p_admin_id: adminId });
  if (typeof key !== "string") return reply(409, { error: "This refund was already handled. Refresh the page." });
  let sent: JsonRecord;
  try {
    sent = await hitpay("/refund", {
      method: "POST",
      headers: { "Idempotency-Key": key },
      body: JSON.stringify({ payment_id: charge.id, amount: Number(cents) / 100 }),
    });
  } catch (error) {
    const note = error instanceof Error ? error.message : "unknown";
    if (isRejection(error) && tooNew(note, claim.paid_at)) {
      await finish("later", null, note);
      return reply(200, { status: "later" });
    }
    if (isRejection(error)) return await rejected(null, note);
    return await waiting(null, note);
  }
  return await settle(sent);
}
