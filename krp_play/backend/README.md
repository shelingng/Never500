# Booking backend and HitPay sandbox

Payments use the **HitPay sandbox** (no real money). The work is split in two:

| Where | Does |
|---|---|
| Supabase Edge Functions (`supabase/functions`) | Open the HitPay checkout, receive the signed webhook, check the payment status |
| This Node server (`krp_play/backend`) | Cancel unpaid bookings, release expired holds, recover payments whose webhook was lost, send confirmation emails |

The Node server does not need a public URL or ngrok when the app runs on the same computer.

| Endpoint | Purpose |
|---|---|
| `POST /api/cancel-payment/:bookingId` | Cancels the signed-in student's unpaid booking |
| `POST /api/resend-confirmation/:bookingId` | Sends a confirmation email that failed earlier |
| `GET /health` | Returns `{"ok":true}` to show the server is up |

## 1. HitPay sandbox account

The team shares **one** HitPay sandbox account, because the keys are stored once in Supabase.
Check with the team before changing them.

1. Sign up at https://dashboard.sandbox.hit-pay.com/register (separate from live HitPay).
   Choose **Singapore** as the country; dummy business details are accepted.
2. **Settings > API Keys**: copy the API key.
3. **Developers > Webhook Endpoints > New Webhook**:
   - URL: `https://<project-ref>.supabase.co/functions/v1/hitpay-webhook`
   - Events: `payment_request.completed` and `payment_request.failed`
   - Copy the salt of **this webhook**, not the API key's salt.

## 2. Supabase

1. Run `database/hitpay_payment.sql` once, then `database/confirm_payment.sql`, in the SQL Editor.
2. **Edge Functions > Secrets**:

| Secret | Value |
|---|---|
| `HITPAY_BASE_URL` | `https://api.sandbox.hit-pay.com` (no `/v1`) |
| `HITPAY_API_KEY` | The API key |
| `HITPAY_SALT` | The webhook's salt |
| `HITPAY_REDIRECT_URL` | Optional: the `https://` address of the deployed app |

3. Run `database/hitpay_refund.sql` for refunds through HitPay.
4. Deploy the functions when their code changes: `npx supabase functions deploy`

## 3. Run the Node server

```powershell
cd krp_play/backend
copy .env.example .env     # first time only, then fill in the values
npm install
npm start
```

`.env` is ignored by git. Never commit it.

In another terminal:

```powershell
cd krp_play
.\run_web.ps1
```

## 4. Test a sandbox payment

1. Book a session and tap **Pay**.
2. Pay by card: `4242 4242 4242 4242`, any future expiry date, any CVC.
   To test a declined payment use `4000 0000 0000 0002`.
3. The booking becomes **Confirmed**.

FPX and Touch 'n Go cannot be tested in the HitPay sandbox.

## Troubleshooting

| Symptom | Likely cause |
|---|---|
| `HitPay sandbox could not start the checkout` | Wrong `HITPAY_API_KEY` secret, or a live key |
| Paid but the booking stays unpaid | Wrong `HITPAY_SALT`, or the webhook URL or events are wrong. See **Edge Functions > hitpay-webhook > Logs** |
| `Could not reach the payment server` when cancelling | `npm start` is not running |
| `HitPay GET returned 401` or `404` in the Node log | `.env` has a key from another HitPay account |

## How payments are checked (SCRUM-77, 79)

| Check | How |
|---|---|
| Only the signed-in owner can pay | `create-hitpay-payment` checks the user and the booking |
| The server sets the amount | Read from `bookings.total_amount`; the app sends only the booking ID |
| The webhook is really from HitPay | `Hitpay-Signature` (HMAC-SHA256) |
| The payment matches the booking | Amount, currency and reference are checked in `confirm_hitpay_payment` |
| Saved all or nothing | Payment, booking and sessions change in one database transaction |
| Repeated result | `already_paid`, nothing changes |

## Pending, expired and late payments (SCRUM-80)

`reconcilePayments` in `app.js` runs at start-up and every 2 minutes.

| Outcome | What happens |
|---|---|
| Unpaid after 10 minutes | The hold is released and the HitPay checkout is closed |
| Paid but the webhook was lost | HitPay is asked directly and the booking is confirmed |
| Paid late, sessions still free | The booking is confirmed (`confirmed_late`) |
| Paid late, session taken, closed or started | A refund `RF-LATE-…` is opened for the admin Refunds page |

## Cancelling an unpaid booking

The server asks HitPay first. If the student already paid, the booking is kept and they are told so.
If a payment is confirmed at the same moment, the booking and its sessions also stay confirmed.

Tests: `npm test` (no network or keys needed).

### Limitations
- Closing a paid session refunds HitPay payments automatically; others are paid back by hand. See `docs/refund-policy.md`.
- The job only checks payments from the last 2 days, and only while this server is running.
- Confirmation emails are sent only while this server is running, for payments from the last day.

## Old Billplz payments

Billplz was replaced by HitPay. Old rows in `payments` and the `billplz_id` column are kept,
so past bookings still show how they were paid.
