import { assertEquals } from "jsr:@std/assert";
import {
  classifyHitPayRequest,
  isSandboxCheckoutUrl,
  paymentRedirectUrl,
} from "./hitpay.ts";

const requestId = "a37930a9-5765-43da-b9fd-49796e91a323";
const reference = "KRP-19186a5f-47ce-46c7-8cfe-88b3d2f1a80f";

const accepted = [
  "https://checkout.sandbox.hit-pay.com/payment-request/@biz/abc/checkout",
  "https://securecheckout.sandbox.hit-pay.com/payment-request/@biz/abc/checkout",
  "https://checkout.sandbox.hit-pay.com/",
  "https://securecheckout.sandbox.hit-pay.com",
];

const rejected = [
  "http://checkout.sandbox.hit-pay.com/payment-request/abc",
  "http://securecheckout.sandbox.hit-pay.com/payment-request/abc",
  "https://checkout.hit-pay.com/payment-request/abc",
  "https://securecheckout.hit-pay.com/payment-request/abc",
  "https://api.hit-pay.com/v1/payment-requests/abc",
  "https://api.sandbox.hit-pay.com/v1/payment-requests/abc",
  "https://checkout.sandbox.hit-pay.com.evil.com/payment-request/abc",
  "https://securecheckout.sandbox.hit-pay.com.evil.com/pay",
  "https://evil.checkout.sandbox.hit-pay.com/payment-request/abc",
  "https://notcheckout.sandbox.hit-pay.com/payment-request/abc",
  "https://checkout.sandbox.hit-pay.com.sandbox.hit-pay.com/pay",
  "https://user:pass@checkout.sandbox.hit-pay.com/payment-request/abc",
  "https://user:pass@securecheckout.sandbox.hit-pay.com/payment-request/abc",
  "https://example.com/checkout.sandbox.hit-pay.com",
  "https://checkout.sandbox.hit-pay.co/pay",
  "",
];

Deno.test("accepts both exact HitPay sandbox checkout hostnames", () => {
  for (const url of accepted) {
    assertEquals(isSandboxCheckoutUrl(url), true, url);
  }
});

Deno.test("rejects production, insecure, and deceptive checkout hosts", () => {
  for (const url of rejected) {
    assertEquals(isSandboxCheckoutUrl(url), false, url);
  }
});

Deno.test("expired sandbox request can be closed after identity checks", () => {
  const result = classifyHitPayRequest({
    expectedId: requestId,
    expectedReference: reference,
    expectedCents: 600n,
    remote: {
      id: requestId,
      amount: "6.00",
      currency: "MYR",
      status: "expired",
      url: "https://checkout.sandbox.hit-pay.com/payment-request/@biz/" + requestId + "/checkout",
      reference_number: reference,
    },
  });
  assertEquals(result.ok, true);
  if (result.ok) assertEquals(result.kind, "terminal");
});

Deno.test("a pending checkout.sandbox URL is reusable", () => {
  const result = classifyHitPayRequest({
    expectedId: requestId,
    expectedReference: reference,
    expectedCents: 600n,
    remote: {
      id: requestId,
      amount: "6.00",
      currency: "MYR",
      status: "pending",
      url: "https://checkout.sandbox.hit-pay.com/payment-request/@biz/checkout",
      reference_number: reference,
    },
  });
  if (!result.ok) throw new Error(result.reason);
  assertEquals(result.kind, "pending");
});

Deno.test("a mismatched reference or deceptive host stays in review", () => {
  const wrongReference = classifyHitPayRequest({
    expectedId: requestId,
    expectedReference: reference,
    expectedCents: 600n,
    remote: {
      id: requestId,
      amount: "6.00",
      currency: "MYR",
      status: "expired",
      url: "https://checkout.sandbox.hit-pay.com/pay",
      reference_number: "KRP-OTHER",
    },
  });
  assertEquals(wrongReference.ok, false);
  if (!wrongReference.ok) assertEquals(wrongReference.reason, "reference");

  const deceptive = classifyHitPayRequest({
    expectedId: requestId,
    expectedReference: reference,
    expectedCents: 600n,
    remote: {
      id: requestId,
      amount: "6.00",
      currency: "MYR",
      status: "pending",
      url: "https://checkout.sandbox.hit-pay.com.evil.com/pay",
      reference_number: reference,
    },
  });
  assertEquals(deceptive.ok, false);
  if (!deceptive.ok) assertEquals(deceptive.reason, "checkout_host");
});

const bookingId = "19186a5f-47ce-46c7-8cfe-88b3d2f1a80f";

Deno.test("payment redirect uses the app result path and ignores HitPay status", () => {
  const local = paymentRedirectUrl({
    bookingId,
    returnOrigin: "http://localhost:5400",
    configured: "https://krp.example.com/old",
  });
  assertEquals(
    local,
    `http://localhost:5400/payment-result?bookingId=${bookingId}`,
  );

  const hosted = paymentRedirectUrl({
    bookingId,
    returnOrigin: "https://krp.example.com",
    configured: "https://krp.example.com/anything",
  });
  assertEquals(
    hosted,
    `https://krp.example.com/payment-result?bookingId=${bookingId}`,
  );

  assertEquals(
    paymentRedirectUrl({
      bookingId,
      returnOrigin: "https://evil.example",
      configured: "https://krp.example.com",
    }),
    `https://krp.example.com/payment-result?bookingId=${bookingId}`,
  );
  assertEquals(
    paymentRedirectUrl({
      bookingId,
      returnOrigin: "http://krp.example.com",
      configured: "https://krp.example.com",
    }),
    `https://krp.example.com/payment-result?bookingId=${bookingId}`,
  );
  assertEquals(
    paymentRedirectUrl({
      bookingId,
      returnOrigin: "https://user:pass@krp.example.com",
      configured: "https://krp.example.com",
    }),
    `https://krp.example.com/payment-result?bookingId=${bookingId}`,
  );
  assertEquals(
    paymentRedirectUrl({
      bookingId: "not-a-booking",
      returnOrigin: "https://krp.example.com",
      configured: "https://krp.example.com",
    }),
    null,
  );
});

Deno.test("payment redirect accepts only the exact configured PWA preview origin", () => {
  const preview = "https://krp-play--mobile-pwa-example.web.app";
  const configured = "https://krp.example.com";
  const target = "/payment-result?bookingId=" + bookingId;
  assertEquals(paymentRedirectUrl({
    bookingId, returnOrigin: preview, configured, preview,
  }), preview + target);
  assertEquals(paymentRedirectUrl({
    bookingId, returnOrigin: preview, configured: undefined, preview,
  }), preview + target);
  for (const invalid of [
    preview + ".evil.example",
    preview + ":444",
    preview + "/unexpected",
    "https://another-preview.web.app",
    "http://krp-play--mobile-pwa-example.web.app",
  ]) {
    assertEquals(paymentRedirectUrl({
      bookingId, returnOrigin: invalid, configured, preview,
    }), configured + target);
  }
  assertEquals(paymentRedirectUrl({
    bookingId, returnOrigin: configured, configured, preview,
  }), configured + target);
  assertEquals(paymentRedirectUrl({
    bookingId, returnOrigin: undefined, configured, preview,
  }), configured + target);
});
