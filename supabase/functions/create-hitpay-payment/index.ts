import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { json, requireUser, serviceClient } from "../_shared/auth.ts";
import {
  classifyHitPayRequest,
  expiresAfter,
  findPaymentRequest,
  HitPayError,
  hitpayRequest,
  isRecord,
  logHitPayCheck,
  paymentRedirectUrl,
  toCents,
} from "../_shared/hitpay.ts";
import { bookingStatusFor, settleHitPayRequest } from "../_shared/settle.ts";

type Claim = Record<string, unknown>;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", {
      headers: {
        "Access-Control-Allow-Origin": "*",
        "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
      },
    });
  }
  if (req.method !== "POST") return json(405, { error: "Method not allowed." });

  const user = await requireUser(req);
  if (user instanceof Response) return user;

  let bookingId = "";
  let returnOrigin: unknown = null;
  try {
    const body = await req.json();
    bookingId = isRecord(body) && typeof body.bookingId === "string" ? body.bookingId : "";
    returnOrigin = isRecord(body) ? body.returnOrigin : null;
  } catch {
    return json(400, { error: "Missing booking." });
  }
  if (!bookingId) return json(400, { error: "Missing booking." });

  const supabase = serviceClient();
  try {
    const claim = await rpc(supabase, "claim_hitpay_checkout", {
      p_user_id: user.id,
      p_booking_id: bookingId,
    });
    const action = String(claim.action ?? "");
    if (action === "not_found") return json(404, { error: "Booking not found." });
    if (action === "hold_expired") {
      return json(409, { error: "Payment window has expired. Please check out again." });
    }
    if (action === "amount_rejected") {
      return json(409, { error: "This booking cannot be paid in the sandbox." });
    }
    if (action === "review") {
      const paymentId = typeof claim.payment_id === "string" ? claim.payment_id : "";
      if (!paymentId) {
        logHitPayCheck({ reason: "missing_payment" });
        return json(409, { error: "This payment needs review before another checkout can be opened." });
      }
      return await recoverReviewedCheckout(supabase, user, paymentId);
    }
    if (action === "other_gateway") {
      return json(409, { error: "This booking already has another payment. A second payment was not started." });
    }
    if (action === "in_progress") {
      return json(409, {
        error: "A HitPay checkout is already being created for this booking. Wait a moment, then tap Pay again.",
      });
    }
    if (action === "confirmed") return checkoutResponse(claim, null);

    const amountCents = toCents(claim.amount);
    const reference = String(claim.reference ?? "");
    if (amountCents == null || !reference || claim.currency !== "MYR") {
      return json(409, { error: "This booking cannot be paid in the sandbox." });
    }

    if (action === "reuse") {
      const remote = await hitpayRequest(`/payment-requests/${claim.request_id}`);
      return await finishFromRemote(supabase, claim, remote, amountCents, reference);
    }

    if (action === "lookup") {
      // An unknown or stale checkout may already exist at HitPay. Search and
      // attach it. Never post a second payment request from this branch.
      const found = await findPaymentRequest(reference, amountCents);
      if (found.kind === "ambiguous") {
        return json(409, { error: "More than one HitPay checkout matches this booking. No new checkout was created." });
      }
      if (found.kind === "one") {
        return await finishFromRemote(supabase, claim, found.request, amountCents, reference);
      }
      return json(409, {
        error: "The earlier sandbox checkout has not been confirmed yet. Tap Pay again to look for it. A second checkout was not created.",
      });
    }

    // action "create" is the only path that posts the first HitPay request.
    // begin_hitpay_post is not called here: a new creating row is younger than
    // three minutes, and that function would report it as already in progress.
    if (action !== "create") {
      return json(409, { error: "This booking already has a HitPay checkout." });
    }
    return await createRemoteCheckout(
      supabase,
      user,
      claim,
      amountCents,
      reference,
      bookingId,
      returnOrigin,
    );
  } catch (error) {
    return await handleHitPayError(error);
  }
});

async function createRemoteCheckout(
  supabase: ReturnType<typeof serviceClient>,
  user: { id: string; email: string | null },
  claim: Claim,
  amountCents: bigint,
  reference: string,
  bookingId: string,
  returnOrigin: unknown,
): Promise<Response> {
  const deadline = String(claim.payment_deadline ?? "");
  const expiry = expiresAfter(deadline);
  if (!expiry) {
    await supabase.rpc("abandon_hitpay_checkout", { p_payment_id: claim.payment_id });
    return json(409, { error: "Payment window has expired. Please check out again." });
  }

  const { data: profile } = await supabase
    .from("profiles")
    .select("full_name")
    .eq("id", user.id)
    .maybeSingle();
  const payload: Record<string, unknown> = {
    amount: Number(amountCents) / 100,
    currency: "MYR",
    // Short reference for people to read; reference_number keeps the full one.
    purpose: `KRP court booking ${shortReference(reference)}`.slice(0, 255),
    reference_number: reference,
    allow_repeated_payments: false,
    expires_after: expiry,
    send_email: false,
    send_sms: false,
  };
  if (user.email) payload.email = user.email;
  if (typeof profile?.full_name === "string" && profile.full_name.trim()) {
    payload.name = profile.full_name.trim().slice(0, 255);
  }
  const redirect = paymentRedirectUrl({
    bookingId,
    returnOrigin,
    configured: Deno.env.get("HITPAY_REDIRECT_URL"),
    preview: Deno.env.get("HITPAY_PWA_PREVIEW_ORIGIN"),
  });
  if (redirect) payload.redirect_url = redirect;

  let created: Record<string, unknown>;
  try {
    created = await hitpayRequest("/payment-requests", {
      method: "POST",
      body: JSON.stringify(payload),
    });
  } catch (error) {
    if (error instanceof HitPayError && error.ambiguous) {
      await supabase.rpc("mark_hitpay_checkout_unknown", { p_payment_id: claim.payment_id });
    } else {
      await supabase.rpc("abandon_hitpay_checkout", { p_payment_id: claim.payment_id });
    }
    throw error;
  }
  return await finishFromRemote(supabase, claim, created, amountCents, reference);
}

async function recoverReviewedCheckout(
  supabase: ReturnType<typeof serviceClient>,
  user: { id: string },
  paymentId: string,
): Promise<Response> {
  const { data: payment, error } = await supabase
    .from("payments")
    .select("id, booking_id, amount, hitpay_payment_request_id, status")
    .eq("id", paymentId)
    .eq("payment_gateway", "hitpay")
    .maybeSingle();
  if (error || !payment) {
    logHitPayCheck({ reason: "missing_payment" });
    return json(409, { error: "This payment needs review before another checkout can be opened." });
  }
  const requestId = payment.hitpay_payment_request_id;
  if (typeof requestId !== "string" || !requestId) {
    logHitPayCheck({ reason: "missing_request_id" });
    return json(409, { error: "This payment needs review before another checkout can be opened." });
  }
  const { data: booking } = await supabase
    .from("bookings")
    .select("booking_reference, total_amount, user_id")
    .eq("id", payment.booking_id)
    .eq("user_id", user.id)
    .maybeSingle();
  if (!booking) return json(404, { error: "Booking not found." });

  const expectedCents = toCents(booking.total_amount);
  const storedCents = toCents(payment.amount);
  if (expectedCents == null || storedCents == null || expectedCents !== storedCents) {
    logHitPayCheck({ reason: "amount", requestId });
    return json(409, { error: "This payment needs review before another checkout can be opened." });
  }
  const reference = typeof booking.booking_reference === "string" ? booking.booking_reference : "";
  const remote = await hitpayRequest(`/payment-requests/${encodeURIComponent(requestId)}`);
  const classified = classifyHitPayRequest({
    expectedId: requestId,
    expectedReference: reference,
    expectedCents,
    remote,
  });
  if (!classified.ok) {
    logHitPayCheck({
      reason: classified.reason,
      requestId,
      status: classified.status,
      host: classified.host,
    });
    return json(409, { error: "This payment needs review before another checkout can be opened." });
  }
  const claim: Claim = {
    payment_id: paymentId,
    reference,
    amount: booking.total_amount,
    currency: "MYR",
  };
  if (classified.kind === "terminal") {
    const linked = await linkCheckout(supabase, claim, requestId, reference, expectedCents, null, "failed");
    if (linked !== "linked") {
      logHitPayCheck({ reason: "link_failed", requestId, status: classified.status });
      return json(409, { error: "This payment needs review before another checkout can be opened." });
    }
    await supabase.rpc("record_hitpay_failure", { p_request_id: requestId });
    const expired = classified.status === "expired";
    return json(409, {
      error: expired
        ? "The sandbox payment expired. Tap Pay again to open a new checkout."
        : "The sandbox payment was not completed. Tap Pay again to open a new checkout.",
    });
  }
  return await finishFromRemote(supabase, claim, remote, expectedCents, reference);
}

async function linkCheckout(
  supabase: ReturnType<typeof serviceClient>,
  claim: Claim,
  requestId: string,
  reference: string,
  amountCents: bigint,
  url: string | null,
  status: "pending" | "failed",
): Promise<string> {
  const linked = await rpcText(supabase, "link_hitpay_request", {
    p_payment_id: claim.payment_id,
    p_reference: reference,
    p_request_id: requestId,
    p_url: url,
    p_amount: Number(amountCents) / 100,
    p_currency: "MYR",
    p_status: status,
  });
  if (linked === "rejected_url" && status === "failed") {
    return await rpcText(supabase, "link_hitpay_request", {
      p_payment_id: claim.payment_id,
      p_reference: reference,
      p_request_id: requestId,
      p_url: null,
      p_amount: Number(amountCents) / 100,
      p_currency: "MYR",
      p_status: "failed",
    });
  }
  return linked;
}

async function finishFromRemote(
  supabase: ReturnType<typeof serviceClient>,
  claim: Claim,
  remote: Record<string, unknown>,
  amountCents: bigint,
  reference: string,
): Promise<Response> {
  const requestId = typeof remote.id === "string" ? remote.id : "";
  const classified = classifyHitPayRequest({
    expectedId: requestId,
    expectedReference: reference,
    expectedCents: amountCents,
    remote,
  });
  if (!classified.ok) {
    logHitPayCheck({
      reason: classified.reason,
      requestId: requestId || null,
      status: classified.status,
      host: classified.host,
    });
    await supabase.rpc("mark_hitpay_review", {
      p_payment_id: claim.payment_id,
      p_request_id: requestId || null,
    });
    const checkoutProblem = classified.reason === "checkout_host" ||
      classified.reason === "missing_url" ||
      classified.reason === "status";
    return json(409, {
      error: checkoutProblem
        ? "HitPay did not return a sandbox checkout page."
        : "HitPay returned a checkout that does not match this booking.",
    });
  }

  if (classified.kind === "terminal") {
    const linked = await linkCheckout(
      supabase,
      claim,
      requestId,
      reference,
      amountCents,
      null,
      "failed",
    );
    if (linked === "linked") {
      await supabase.rpc("record_hitpay_failure", { p_request_id: requestId });
    }
    return json(409, {
      error: "The sandbox payment was not completed. Tap Pay again to open a new checkout.",
    });
  }

  if (classified.kind === "completed") {
    const paymentId = typeof claim.payment_id === "string" ? claim.payment_id : null;
    const outcome = await settleHitPayRequest(supabase, requestId, paymentId);
    const bookingStatus = bookingStatusFor(outcome, "pending_payment");
    if (bookingStatus === "confirmed" || outcome === "refund_required") {
      return json(200, {
        paymentUrl: null,
        paymentRequestId: requestId,
        bookingStatus,
        outcome,
        currency: "MYR",
        reference,
        amount: claim.amount ?? null,
      });
    }
    logHitPayCheck({ reason: outcome, requestId, status: classified.status });
    return json(409, { error: "HitPay returned a payment that does not match this booking." });
  }

  const linked = await linkCheckout(
    supabase,
    claim,
    requestId,
    reference,
    amountCents,
    classified.url,
    "pending",
  );
  if (linked !== "linked") {
    logHitPayCheck({ reason: "link_failed", requestId, status: classified.status });
    return json(409, { error: "This HitPay checkout could not be saved." });
  }
  return checkoutResponse(claim, classified.url, requestId);
}

function checkoutResponse(claim: Claim, url: string | null, requestId?: string): Response {
  return json(200, {
    paymentUrl: url,
    paymentRequestId: requestId ?? claim.request_id ?? null,
    bookingStatus: claim.booking_status ??
      (claim.action === "confirmed" ? "confirmed" : "pending_payment"),
    paymentDeadline: claim.payment_deadline ?? null,
    reference: claim.reference ?? null,
    amount: claim.amount ?? null,
    currency: "MYR",
  });
}

async function handleHitPayError(error: unknown): Promise<Response> {
  if (error instanceof HitPayError) {
    console.error("HitPay sandbox request failed", error.status, error.message);
    if (error.ambiguous) {
      return json(504, {
        error: "HitPay did not confirm whether the checkout was created. Tap Pay again. A second checkout will not be created until the first one is found.",
      });
    }
    return json(502, { error: "HitPay sandbox could not start the checkout." });
  }
  console.error("create-hitpay-payment failed", error instanceof Error ? error.message : "unknown");
  return json(500, { error: "Payment could not be started." });
}

async function rpc(
  supabase: ReturnType<typeof serviceClient>,
  name: string,
  args: Record<string, unknown>,
): Promise<Claim> {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw new Error(error.message);
  if (!isRecord(data)) throw new Error(`${name} returned no result.`);
  return data;
}

async function rpcText(
  supabase: ReturnType<typeof serviceClient>,
  name: string,
  args: Record<string, unknown>,
): Promise<string> {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw new Error(error.message);
  return String(data ?? "");
}

/** "KRP-a77825f0-ba26-..." -> "KRP-A77825F0", same as the app's short reference. */
function shortReference(reference: string): string {
  const m = /^([A-Za-z]+-)?([0-9a-fA-F]{8})-[0-9a-fA-F]{4}-/.exec(reference);
  return m ? `${m[1] ?? ""}${m[2].toUpperCase()}` : reference;
}
