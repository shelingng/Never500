# SCRUM-19 follow-up: dashboard and verified payment notifications

Review branch based on main at 473488e294d8258a3dc5185b7ea87a736fbed797.
No live data was changed.

## Behaviour

- Dashboard retains the last successful result while background refreshes run, coalesces
  Realtime bursts, serializes requests, and polls every 45 seconds as a fallback.
- Daily / Weekly / Monthly mean today / trailing 7 / trailing 30 Malaysia calendar days.
  Booking counts use session date (including unpaid/cancelled records, but excluding
  demo and closed records). Active counts only confirmed/paid/booked reservations.
  Gross revenue uses matching paid MYR records by payment date, counts each booking
  once, and preserves cents. It is not net revenue after refunds. Manual reservations
  without a recorded payment do not count as revenue. Pending reports show the whole
  unresolved inbox rather than dropping older cases.
- A HitPay request must have a distinct successful charge before settlement. A request
  marked completed before charge details are available remains pending and the webhook
  asks for a retry. The owner-only status check can still verify server-side.
- The SQL follow-up guard prevents request-ID-only payment records from generating
  admin notifications. No historical alerts are changed or backfilled.

## Review and deployment (shared environment)

1. Run `flutter test test/admin_overview_metrics_test.dart` and `flutter analyze`
   from krp_play. Test dashboard refreshes and tap-through counts.
2. Run `deno test --allow-env supabase/functions/_shared/settle_test.ts` from repo root
   and the existing HitPay and database test suites. The mock never calls HitPay.
3. In database/tests, install existing dependencies and run
   `node admin19_verified_charge.test.cjs` (disposable PGlite).
4. Coordinate with the HitPay owner before deploying the updated HitPay functions
   that import _shared/settle.ts. Test in sandbox with pending, cancelled, failed,
   succeeded and delayed-charge cases. Do not deploy from this branch before review.
5. Apply database/admin19_verified_charge.sql only where the existing SCRUM-19
   notification schema has already been installed. No backfill should be run.
6. The previous HTTP 401 webhook errors require checking the endpoint's signing salt
   against the Supabase HITPAY_SALT secret; do not relax signature verification.
7. FCM HTTP 503 requires configuring KRP_FCM_SERVICE_ACCOUNT in the Edge Function
   secrets, not the Flutter client. Never put the service account JSON or private
   VAPID key in Git. Rotate the previously exposed VAPID private key pair, update
   the public key and re-register devices. Native iOS additionally requires APNs.
   Test foreground, background, two-admin delivery and logout on actual devices.

## Local verification

11 HitPay tests passed with Node's TypeScript transform and a local Deno compatibility
shim; PGlite admin notification test passed with the stricter charge guard. Flutter
and Deno binaries were not available for native execution.
