import { assertEquals } from "jsr:@std/assert";
import { HitPayError } from "./hitpay.ts";
import { sendHitPayRefund } from "./refund.ts";

type Json = Record<string, unknown>;
const ready = {
  action: "ready", amount: 6, request_id: "req", charge_id: "ch",
  refunded_before: 0, sent: false, hitpay_refund_id: null,
};

async function run(options: { claim?: Json; refunded?: string; post?: Json | Error; get?: Error; known?: Json; refundedAfter?: string }) {
  const outcomes: string[] = [];
  const posts: RequestInit[] = [];
  const rpc = (name: string, args: Json) => {
    if (name === "claim_hitpay_refund") return Promise.resolve({ ...ready, ...options.claim });
    if (name === "send_hitpay_refund") return Promise.resolve("key-1");
    outcomes.push(`${args.p_outcome}:${args.p_hitpay_refund_id}`);
    return Promise.resolve(null);
  };
  const hitpay = (path: string, init?: RequestInit) => {
    if (init?.method === "POST") {
      posts.push(init);
      const post = options.post ?? { id: "rf", status: "succeeded" };
      return post instanceof Error ? Promise.reject(post) : Promise.resolve(post);
    }
    if (path.startsWith("/refund/")) return Promise.resolve(options.known!);
    if (options.get) return Promise.reject(options.get);
    return Promise.resolve({
      id: "req",
      payments: [{ id: "ch", status: "succeeded", amount: "12.00", refunded_amount: (posts.length || options.known ? options.refundedAfter : null) ?? options.refunded ?? "0.00" }],
    });
  };
  let status: number;
  try {
    status = (await sendHitPayRefund(rpc, hitpay, "r1", "admin")).status;
  } catch {
    status = 0;
  }
  return { status, outcomes, posts };
}

Deno.test("a confirmed refund is saved with its HitPay id", async () => {
  const r = await run({});
  assertEquals([r.status, r.outcomes], [200, ["refunded:rf"]]);
  assertEquals(JSON.parse(String(r.posts[0].body)), { payment_id: "ch", amount: 6 });
  assertEquals(new Headers(r.posts[0].headers).get("Idempotency-Key"), "key-1");
});

Deno.test("no answer keeps the refund waiting, not refunded", async () => {
  const r = await run({ post: new HitPayError("timeout", 504, true) });
  assertEquals([r.status, r.outcomes], [202, ["waiting:null"]]);
});

Deno.test("a refund HitPay already made is not sent again", async () => {
  const r = await run({ refunded: "6.00" });
  assertEquals([r.status, r.outcomes, r.posts.length], [200, ["refunded:null"], 0]);
});

Deno.test("an earlier session's refund does not count for this one", async () => {
  const r = await run({ refunded: "6.00", claim: { refunded_before: 6 } });
  assertEquals([r.outcomes, r.posts.length], [["refunded:rf"], 1]);
});

Deno.test("an unexplained amount at HitPay stops the refund", async () => {
  const r = await run({ refunded: "2.00" });
  assertEquals([r.status, r.outcomes, r.posts.length], [409, ["rejected:null"], 0]);
  // An earlier try may still have gone through, so it must not be paid by hand.
  const sent = await run({ refunded: "2.00", claim: { sent: true } });
  assertEquals([sent.outcomes, sent.posts.length], [["released:null"], 0]);
});

Deno.test("a clear no from HitPay can be retried", async () => {
  const r = await run({ post: new HitPayError("Insufficient balance", 422, false) });
  assertEquals([r.status, r.outcomes], [502, ["rejected:null"]]);
});

Deno.test("nothing is sent when HitPay cannot be checked", async () => {
  const r = await run({ get: new HitPayError("down", 503, true) });
  assertEquals([r.status, r.outcomes, r.posts.length], [0, ["released:null"], 0]);
});

Deno.test("an unfinished refund is looked up, not sent again", async () => {
  const claim = { hitpay_refund_id: "rf" };
  const later = await run({ claim, known: { id: "rf", status: "pending" } });
  assertEquals([later.status, later.outcomes, later.posts.length], [202, ["waiting:rf"], 0]);
  const done = await run({ claim, known: { id: "rf", status: "succeeded" } });
  assertEquals([done.status, done.outcomes, done.posts.length], [200, ["refunded:rf"], 0]);
});

Deno.test("an unclear status is settled from HitPay's payment record", async () => {
  const post = { id: "rf", status: "processed" };
  assertEquals((await run({ post, refundedAfter: "6.00" })).outcomes, ["refunded:rf"]);
  assertEquals((await run({ post })).outcomes, ["waiting:rf"]);
  const claim = { hitpay_refund_id: "rf", sent: true };
  const again = await run({ claim, known: { id: "rf", status: "processed" }, refundedAfter: "6.00" });
  assertEquals([again.outcomes, again.posts.length], [["refunded:rf"], 0]);
});

Deno.test("a payment that is too new is tried again later, an old one fails", async () => {
  const post = new HitPayError("This charge cannot be refunded as it has not been confirmed yet or ...", 422, false);
  const ago = (days: number) => ({ paid_at: new Date(Date.now() - days * 86400000).toISOString() });
  const fresh = await run({ post, claim: ago(0) });
  assertEquals([fresh.status, fresh.outcomes], [200, ["later:null"]]);
  assertEquals((await run({ post, claim: ago(5) })).outcomes, ["rejected:null"]);
});

Deno.test("a refund that is not allowed never reaches HitPay", async () => {
  const r = await run({ claim: { action: "amount_exceeded" } });
  assertEquals([r.status, r.outcomes, r.posts.length], [409, [], 0]);
});
