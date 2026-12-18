import { assertEquals } from "jsr:@std/assert";
import { settleHitPayRequest } from "./settle.ts";
import type { SupabaseClient } from "npm:@supabase/supabase-js@2";

const base = {
  id: "mock-request", reference_number: "mock-reference", amount: "6.50",
  currency: "MYR", url: "https://checkout.sandbox.hit-pay.com/mock",
};
const charge = { id: "mock-charge", status: "succeeded", amount: "6.50", currency: "MYR" };

async function run(remote: Record<string, unknown>) {
  const oldFetch = globalThis.fetch;
  const keys = ["HITPAY_BASE_URL", "HITPAY_API_KEY"];
  const values = keys.map((key) => Deno.env.get(key));
  const calls: { name: string; params: Record<string, unknown> }[] = [];
  try {
    Deno.env.set(keys[0], "https://api.sandbox.hit-pay.com");
    Deno.env.set(keys[1], "mock-only");
    globalThis.fetch = async () => Response.json({ ...base, ...remote });
    const db = {
      rpc: async (name: string, params: Record<string, unknown>) => {
        calls.push({ name, params });
        return { data: name === "link_hitpay_request" ? "linked" : "confirmed", error: null };
      },
    } as unknown as SupabaseClient;
    const outcome = await settleHitPayRequest(db, base.id);
    return { outcome, calls };
  } finally {
    globalThis.fetch = oldFetch;
    keys.forEach((key, i) => {
      const old = values[i];
      if (old === undefined) Deno.env.delete(key);
      else Deno.env.set(key, old);
    });
  }
}

Deno.test("a pending payment never confirms", async () => {
  const result = await run({ status: "pending" });
  assertEquals(result, { outcome: "pending", calls: [] });
});
Deno.test("completed request without a distinct successful charge stays pending", async () => {
  for (const payments of [undefined, [], [{ ...charge, status: "pending" }],
    [{ ...charge, id: "" }], [{ ...charge, id: base.id }]]) {
    assertEquals(await run({ status: "completed", payments }), { outcome: "pending", calls: [] });
  }
});
Deno.test("wrong amount or currency does not confirm", async () => {
  for (const payment of [{ ...charge, amount: "1.00" }, { ...charge, currency: "USD" }]) {
    const result = await run({ status: "completed", payments: [payment] });
    assertEquals(result, { outcome: "amount_mismatch", calls: [] });
  }
});
Deno.test("valid charge records its own ID and exact cents", async () => {
  const result = await run({ status: "completed", payments: [charge] });
  assertEquals(result.outcome, "confirmed");
  assertEquals(result.calls.map((c) => c.name), ["link_hitpay_request", "confirm_hitpay_payment"]);
  assertEquals(result.calls[1].params.p_transaction_ref, charge.id);
  assertEquals(result.calls[1].params.p_amount, 6.5);
});
Deno.test("a future payment timestamp does not become paid_at", async () => {
  const result = await run({ status: "completed", payments: [{ ...charge, updated_at: "2099-01-01T00:00:00Z" }] });
  assertEquals(Date.parse(String(result.calls[1].params.p_paid_at)) <= Date.now(), true);
});
