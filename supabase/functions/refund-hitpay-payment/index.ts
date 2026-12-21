import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { corsHeaders, json, requireAdmin, serviceClient } from "../_shared/auth.ts";
import { HitPayError, hitpayRequest, isRecord } from "../_shared/hitpay.ts";
import { sendHitPayRefund } from "../_shared/refund.ts";

// SCRUM-91: an admin sends one saved refund back through the HitPay sandbox.
// The app sends only the refund id. The amount comes from the database.
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json(405, { error: "Method not allowed." });

  const admin = await requireAdmin(req);
  if (admin instanceof Response) return admin;

  let refundId = "";
  try {
    const body = await req.json();
    refundId = isRecord(body) && typeof body.refundId === "string" ? body.refundId : "";
  } catch {
    // Handled below.
  }
  if (!/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(refundId)) {
    return json(400, { error: "Missing refund." });
  }

  const supabase = serviceClient();
  try {
    const result = await sendHitPayRefund(
      async (name, args) => {
        const { data, error } = await supabase.rpc(name, args);
        if (error) throw new Error(`${name}: ${error.message}`);
        return data;
      },
      hitpayRequest,
      refundId,
      admin.id,
    );
    return json(result.status, result.body);
  } catch (error) {
    console.error("HitPay refund failed", error instanceof Error ? error.message : "unknown");
    return error instanceof HitPayError
      ? json(502, { error: "Could not check the payment with HitPay. No new refund was sent. Please try again." })
      : json(500, { error: "The refund could not be saved. Refresh the page and check it again." });
  }
});
