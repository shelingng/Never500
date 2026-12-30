// HitPay sandbox client. Credentials stay in Edge Function secrets.
// HITPAY_BASE_URL is the origin only, for example https://api.sandbox.hit-pay.com.
// HITPAY_SALT is the salt of the sandbox webhook endpoint, not the API-key salt.

export const SANDBOX_API_HOST = "api.sandbox.hit-pay.com";
export const SANDBOX_CHECKOUT_HOSTS = [
  "checkout.sandbox.hit-pay.com",
  "securecheckout.sandbox.hit-pay.com",
] as const;

export class HitPayError extends Error {
  constructor(
    message: string,
    readonly status: number,
    readonly ambiguous: boolean,
  ) {
    super(message);
    this.name = "HitPayError";
  }
}

type JsonRecord = Record<string, unknown>;

export function isRecord(value: unknown): value is JsonRecord {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

export function sandboxApiOrigin(): string {
  const raw = Deno.env.get("HITPAY_BASE_URL")?.trim() ?? "";
  if (!raw) throw new HitPayError("HitPay sandbox is not configured.", 500, false);
  let url: URL;
  try {
    url = new URL(raw);
  } catch {
    throw new HitPayError("HITPAY_BASE_URL is not a valid URL.", 500, false);
  }
  const path = url.pathname.replace(/\/+$/, "").replace(/\/v1$/i, "");
  if (
    url.protocol !== "https:" ||
    url.hostname !== SANDBOX_API_HOST ||
    url.username ||
    url.password ||
    url.search ||
    url.hash ||
    (path !== "" && path !== "/")
  ) {
    throw new HitPayError(
      "HITPAY_BASE_URL must be the HitPay sandbox origin without /v1.",
      500,
      false,
    );
  }
  return url.origin;
}

export function isSandboxCheckoutUrl(value: unknown): value is string {
  if (typeof value !== "string" || !value) return false;
  try {
    const url = new URL(value);
    return url.protocol === "https:" &&
      url.username === "" &&
      url.password === "" &&
      (SANDBOX_CHECKOUT_HOSTS as readonly string[]).includes(url.hostname);
  } catch {
    return false;
  }
}

export function checkoutHostname(value: unknown): string | null {
  if (typeof value !== "string" || !value) return null;
  try {
    return new URL(value).hostname;
  } catch {
    return null;
  }
}

const terminalCheckoutStatuses = new Set(["failed", "expired", "canceled", "inactive"]);

export function classifyHitPayRequest(input: {
  expectedId: string;
  expectedReference: string;
  expectedCents: bigint;
  remote: JsonRecord;
}): { ok: true; kind: "pending" | "terminal" | "completed"; url: string | null; status: string } | {
  ok: false;
  reason: string;
  host: string | null;
  status: string | null;
} {
  const requestId = typeof input.remote.id === "string" ? input.remote.id : "";
  const status = typeof input.remote.status === "string" ? input.remote.status : null;
  const host = checkoutHostname(input.remote.url);
  if (!requestId || requestId !== input.expectedId) {
    return { ok: false, reason: "request_id", host, status };
  }
  if (!currencyIsMyr(input.remote.currency)) {
    return { ok: false, reason: "currency", host, status };
  }
  if (input.remote.reference_number !== input.expectedReference) {
    return { ok: false, reason: "reference", host, status };
  }
  const cents = toCents(input.remote.amount);
  if (cents == null || cents !== input.expectedCents) {
    return { ok: false, reason: "amount", host, status };
  }
  const url = isSandboxCheckoutUrl(input.remote.url) ? input.remote.url : null;
  if (status != null && terminalCheckoutStatuses.has(status)) {
    return { ok: true, kind: "terminal", url, status };
  }
  if (status === "completed") return { ok: true, kind: "completed", url, status };
  if (status !== "pending") return { ok: false, reason: "status", host, status };
  if (!url) {
    return { ok: false, reason: host ? "checkout_host" : "missing_url", host, status };
  }
  return { ok: true, kind: "pending", url, status };
}

export function logHitPayCheck(fields: {
  reason: string;
  requestId?: string | null;
  status?: string | null;
  host?: string | null;
}): void {
  console.log(JSON.stringify({
    source: "hitpay_validation",
    reason: fields.reason,
    requestId: fields.requestId ?? null,
    status: fields.status ?? null,
    host: fields.host ?? null,
  }));
}

export function toCents(value: unknown): bigint | null {
  if (typeof value === "number") {
    if (!Number.isFinite(value) || value < 0) return null;
    return BigInt(Math.round((value + Number.EPSILON) * 100));
  }
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  if (!/^\d+(\.\d+)?$/.test(trimmed)) return null;
  const [whole, fraction = ""] = trimmed.split(".");
  const padded = `${fraction}00`.slice(0, 2);
  const extra = fraction.slice(2).replace(/0+$/, "");
  if (extra !== "") return null;
  return BigInt(whole) * 100n + BigInt(padded);
}

export function currencyIsMyr(value: unknown): boolean {
  return typeof value === "string" && value.trim().toUpperCase() === "MYR";
}

const bookingIdPattern =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function configuredHttpsOrigin(configured: string | undefined): string | null {
  const raw = configured?.trim() ?? "";
  if (!raw) return null;
  try {
    const url = new URL(raw);
    if (url.protocol !== "https:" || url.username || url.password) return null;
    return url.origin;
  } catch {
    return null;
  }
}

function returnOrigin(value: unknown, allowedOrigins: ReadonlySet<string>): string | null {
  if (typeof value !== "string" || !value.trim()) return null;
  let url: URL;
  try {
    url = new URL(value.trim());
  } catch {
    return null;
  }
  if (url.username || url.password || url.search || url.hash) return null;
  const path = url.pathname.replace(/\/+$/, "");
  if (path !== "" && path !== "/") return null;
  const host = url.hostname.toLowerCase();
  const local = host === "localhost" || host === "127.0.0.1";
  if (url.protocol === "http:") {
    if (!local) return null;
  } else if (url.protocol !== "https:") {
    return null;
  }
  if (!local && !allowedOrigins.has(url.origin)) return null;
  return url.origin;
}

/// Where HitPay may send the browser. The booking id is added here so the
/// result screen knows which row to ask the server about. HitPay's status
/// query is not accepted as proof.
export function paymentRedirectUrl(input: {
  bookingId: string;
  returnOrigin: unknown;
  configured: string | undefined;
  // Optional additional origin for the team's sandbox PWA preview.
  preview?: string;
}): string | null {
  if (!bookingIdPattern.test(input.bookingId)) return null;
  const configuredOrigin = configuredHttpsOrigin(input.configured);
  const previewOrigin = configuredHttpsOrigin(input.preview);
  const allowedOrigins = new Set<string>();
  if (configuredOrigin) allowedOrigins.add(configuredOrigin);
  if (previewOrigin) allowedOrigins.add(previewOrigin);
  const clientOrigin = returnOrigin(input.returnOrigin, allowedOrigins);
  const origin = clientOrigin ?? configuredOrigin;
  if (!origin) return null;
  const url = new URL("/payment-result", origin);
  url.searchParams.set("bookingId", input.bookingId);
  return url.toString();
}

export function expiresAfter(deadlineIso: string): string | null {
  const deadline = new Date(deadlineIso).getTime();
  if (!Number.isFinite(deadline)) return null;
  const minutes = Math.floor((deadline - Date.now()) / 60000);
  if (minutes < 1) return null;
  return `${Math.min(minutes, 10)} mins`;
}

function apiKey(): string {
  const key = Deno.env.get("HITPAY_API_KEY")?.trim() ?? "";
  if (!key) throw new HitPayError("HitPay sandbox is not configured.", 500, false);
  return key;
}

export async function hitpayRequest(
  path: string,
  init: RequestInit = {},
): Promise<JsonRecord> {
  const origin = sandboxApiOrigin();
  const headers = new Headers(init.headers);
  headers.set("X-BUSINESS-API-KEY", apiKey());
  if (init.body) headers.set("Content-Type", "application/json");
  let response: Response;
  try {
    response = await fetch(`${origin}/v1${path}`, {
      ...init,
      headers,
      signal: AbortSignal.timeout(20_000),
    });
  } catch (error) {
    const name = error instanceof Error ? error.name : "";
    throw new HitPayError(
      "HitPay sandbox did not respond.",
      504,
      name === "TimeoutError" || name === "AbortError" || error instanceof TypeError,
    );
  }
  const text = await response.text();
  let body: unknown = {};
  if (text) {
    try {
      body = JSON.parse(text);
    } catch {
      body = { message: text.slice(0, 300) };
    }
  }
  if (!response.ok) {
    const message = isRecord(body) && typeof body.message === "string"
      ? body.message
      : "HitPay sandbox rejected the request.";
    throw new HitPayError(
      message,
      response.status,
      response.status >= 500 || response.status === 408 || response.status === 429,
    );
  }
  if (!isRecord(body)) {
    throw new HitPayError("HitPay sandbox returned an unexpected response.", 502, true);
  }
  return body;
}

export function paymentRequestsFrom(body: JsonRecord): JsonRecord[] {
  const direct = body.data;
  if (Array.isArray(direct)) return direct.filter(isRecord);
  if (isRecord(direct) && Array.isArray(direct.data)) return direct.data.filter(isRecord);
  if (typeof body.id === "string" && typeof body.reference_number === "string") return [body];
  return [];
}

export async function findPaymentRequest(
  reference: string,
  amountCents: bigint,
): Promise<{ kind: "none" | "ambiguous" } | { kind: "one"; request: JsonRecord }> {
  const listed = await hitpayRequest(
    `/payment-requests?per_page=100&search=${encodeURIComponent(reference)}`,
  );
  const matches = paymentRequestsFrom(listed).filter((row) =>
    row.reference_number === reference &&
    currencyIsMyr(row.currency) &&
    toCents(row.amount) === amountCents
  );
  if (matches.length === 0) return { kind: "none" };
  const completed = matches.filter((row) => row.status === "completed");
  const pending = matches.filter((row) => row.status === "pending");
  const terminal = matches.filter((row) =>
    row.status === "failed" || row.status === "expired" ||
    row.status === "canceled" || row.status === "inactive"
  );
  if (completed.length > 1 || pending.length > 1) return { kind: "ambiguous" };
  if (completed.length === 1 && pending.length === 0) return { kind: "one", request: completed[0] };
  if (pending.length === 1 && completed.length === 0) return { kind: "one", request: pending[0] };
  if (completed.length + pending.length > 0) return { kind: "ambiguous" };
  if (terminal.length === 1 && matches.length === 1) return { kind: "one", request: terminal[0] };
  return { kind: "ambiguous" };
}

export function succeededCharge(request: JsonRecord): JsonRecord | null {
  const payments = request.payments;
  if (!Array.isArray(payments) || payments.length === 0) return null;
  const succeeded = payments.filter(isRecord).find((payment) => {
    const status = String(payment.status ?? "").toLowerCase();
    return status === "succeeded" || status === "completed" || status === "paid";
  });
  return succeeded ?? null;
}

export async function verifyWebhookSignature(
  rawBody: Uint8Array,
  signature: string | null,
): Promise<boolean> {
  const salt = Deno.env.get("HITPAY_SALT")?.trim() ?? "";
  if (!salt || !signature) return false;
  const received = signature.trim().toLowerCase();
  if (!/^[0-9a-f]{64}$/.test(received)) return false;
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(salt),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signed = await crypto.subtle.sign("HMAC", key, rawBody);
  const expected = [...new Uint8Array(signed)]
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
  let mismatch = 0;
  for (let i = 0; i < expected.length; i++) {
    mismatch |= expected.charCodeAt(i) ^ received.charCodeAt(i);
  }
  return mismatch === 0;
}

export function actualPaymentMethod(payment: JsonRecord | null): string | null {
  if (!payment) return null;
  const raw = payment.payment_type ?? payment.payment_method ?? payment.method;
  if (typeof raw !== "string") return null;
  const method = raw.trim().toLowerCase();
  if (!method || method.length > 80) return null;
  return method;
}
