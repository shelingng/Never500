import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { json, requireUser, serviceClient } from "../_shared/auth.ts";
import { HitPayError, isRecord } from "../_shared/hitpay.ts";
import { bookingStatusFor, settleHitPayRequest } from "../_shared/settle.ts";

// Owner-only status check. The amount and paid flag come from HitPay Sandbox,
// never from the Flutter request.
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
  try {
    const body = await req.json();
    bookingId = isRecord(body) && typeof body.bookingId === "string" ? body.bookingId : "";
  } catch {
    return json(400, { error: "Missing booking." });
  }
  if (!bookingId) return json(400, { error: "Missing booking." });

  const supabase = serviceClient();
  const { data: booking, error } = await supabase
    .from("bookings")
    .select("id, status, payment_deadline")
    .eq("id", bookingId)
    .eq("user_id", user.id)
    .maybeSingle();
  if (error) return json(500, { error: "Could not load booking." });
  if (!booking) return json(404, { error: "Booking not found." });

  let outcome: string | null = null;
  let lastAttempt: string | null = null;
  if (booking.status !== "confirmed") {
    const { data: payment } = await supabase
      .from("payments")
      .select("hitpay_payment_request_id, status")
      .eq("booking_id", booking.id)
      .eq("payment_gateway", "hitpay")
      .not("hitpay_payment_request_id", "is", null)
      .order("created_at", { ascending: false })
      .limit(1)
      .maybeSingle();
    const requestId = payment?.hitpay_payment_request_id;
    if (typeof requestId === "string" && requestId) {
      try {
        outcome = await settleHitPayRequest(supabase, requestId);
        lastAttempt = outcome === "confirmed" || outcome === "confirmed_late" ||
            outcome === "already_paid" || outcome === "refund_required"
          ? "completed"
          : outcome === "failed" || outcome === "expired" || outcome === "canceled"
          ? "failed"
          : "pending";
      } catch (caught) {
        const message = caught instanceof HitPayError
          ? caught.message
          : caught instanceof Error
          ? caught.message
          : "unknown";
        console.error("HitPay status check failed", message);
        return json(502, { error: "Could not check the sandbox payment." });
      }
    } else if (payment?.status === "failed") {
      lastAttempt = "failed";
    }
  }

  const { data: fresh } = await supabase
    .from("bookings")
    .select("status, payment_deadline")
    .eq("id", booking.id)
    .eq("user_id", user.id)
    .maybeSingle();
  const current = fresh?.status ?? booking.status;
  return json(200, {
    bookingStatus: outcome ? bookingStatusFor(outcome, current) : current,
    paymentDeadline: fresh?.payment_deadline ?? booking.payment_deadline,
    lastAttempt,
    outcome,
    currency: "MYR",
  });
});
