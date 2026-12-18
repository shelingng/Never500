import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { json, serviceClient } from "../_shared/auth.ts";
import { HitPayError, isRecord, verifyWebhookSignature } from "../_shared/hitpay.ts";
import { settleHitPayRequest } from "../_shared/settle.ts";

// Public endpoint. HitPay cannot send a Supabase user token.
// The body is accepted only after Hitpay-Signature matches HITPAY_SALT,
// which must be this webhook endpoint's own salt. The redirect URL is not used.
Deno.serve(async (req) => {
  if (req.method !== "POST") return json(405, { error: "Method not allowed." }, false);
  const raw = new Uint8Array(await req.arrayBuffer());
  const signature = req.headers.get("Hitpay-Signature");
  if (!await verifyWebhookSignature(raw, signature)) {
    console.warn("Rejected HitPay webhook with an invalid signature.");
    return json(401, { error: "Invalid signature." }, false);
  }

  let body: unknown;
  try {
    body = JSON.parse(new TextDecoder().decode(raw));
  } catch {
    return json(400, { error: "Invalid JSON." }, false);
  }
  if (!isRecord(body) || typeof body.id !== "string" || !body.id) {
    return json(400, { error: "Missing payment request." }, false);
  }

  const eventObject = req.headers.get("Hitpay-Event-Object");
  const eventType = req.headers.get("Hitpay-Event-Type");
  if (eventObject && eventObject !== "payment_request") {
    return json(200, { ok: true, ignored: eventObject }, false);
  }
  if (eventType && eventType !== "completed" && eventType !== "failed") {
    return json(200, { ok: true, ignored: eventType }, false);
  }

  try {
    const outcome = await settleHitPayRequest(serviceClient(), body.id);
    if (outcome === "pending" && (eventType === "completed" || !eventType)) {
      // The provider's successful charge may not be visible yet. Retry rather
      // than acknowledging a completion without verified payment evidence.
      return json(503, { error: "Payment verification pending." }, false);
    }
    if (outcome === "unknown_request") {
      // The checkout row may not be linked yet. Ask HitPay to retry.
      return json(500, { error: "Payment request is not linked yet." }, false);
    }
    console.log(`HitPay webhook ${body.id}: ${outcome}`);
    return json(200, { ok: true, outcome }, false);
  } catch (error) {
    const message = error instanceof HitPayError ? error.message : error instanceof Error ? error.message : "unknown";
    console.error("HitPay webhook failed", message);
    return json(500, { error: "Webhook could not be processed." }, false);
  }
});
