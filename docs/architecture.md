# KRP Play architecture, schema and state transitions (SCRUM-33)

This is the agreed reference for how the system is split, what each table holds,
which states a record can be in, and who is allowed to move it between states.
It documents the system **as built on `main`** (after the move from Billplz to HitPay). Section 9 lists the places
where the current code does not yet follow these rules; they are open items, not hidden ones.

Related documents:
- [atomic-checkout.md](atomic-checkout.md): cart reservation in detail (SCRUM-15)
- [krp_play/backend/README.md](../krp_play/backend/README.md): HitPay setup and running the booking backend

---

## 1. Components and responsibilities

```mermaid
flowchart LR
  A[Flutter app<br/>student + admin UI] -- "Supabase Auth, RLS-limited reads,<br/>reserve_cart / slot_availability RPC" --> D[(Supabase<br/>PostgreSQL)]
  A -- "user JWT<br/>create-hitpay-payment, hitpay-payment-status" --> E[Supabase Edge Functions]
  A -- "HTTPS + user JWT<br/>cancel-payment" --> B[Booking backend<br/>Node/Express app.js]
  E -- "service_role key<br/>HitPay RPCs" --> D
  B -- "service_role key<br/>confirm/expire RPCs" --> D
  E -- "API key<br/>create / read checkouts" --> P[HitPay sandbox]
  B -- "API key<br/>read / close checkouts" --> P
  P -- "signed webhook" --> E
  P -. "browser redirect<br/>(display only)" .-> A
```

| Part | Is responsible for | Must never |
|---|---|---|
| **Flutter app** (`krp_play/lib`) | UI, sign-in, showing availability, building the cart, calling `reserve_cart`, opening the HitPay page, showing status | Hold secret keys; set prices, categories, roles or payment success; treat the HitPay redirect as proof of payment |
| **Edge Functions** (`supabase/functions`) | Creating HitPay checkouts from the **stored** booking amount; verifying webhooks; confirming payments | Accept an amount from the app; expose the `service_role` or HitPay key |
| **Booking backend** (`krp_play/backend/app.js`) | Cancelling unpaid bookings; confirmation emails; the 2-minute job (expired holds, lost webhooks) | Expose the `service_role` or HitPay key |
| **Database** (Supabase, `database/*.sql`) | Source of truth; RLS; price calculation; atomic state changes in `security definer` functions; slot uniqueness | Let `anon`/students write bookings, items or payments directly |
| **HitPay** | Taking the money; signed webhook with the result | — |

**Trust rule:** anything about **money, price, category, role or payment success** is decided by the
database or the backend, never by the app.

---

## 2. Data model (ERD)

```mermaid
erDiagram
  profiles ||--o{ bookings : "user_id"
  bookings ||--|{ booking_items : "booking_id"
  time_slots ||--o{ booking_items : "time_slot_id"
  facilities ||--o{ time_slots : "facility_id"
  bookings ||--o{ payments : "booking_id"
  bookings ||--o{ refunds : "booking_id"
  payments ||--o{ refunds : "payment_id"
  refunds ||--o{ refund_events : "refund_id"
  profiles ||--o{ reports : "user_id"
  bookings |o--o{ reports : "related_booking_id"
  reports ||--o{ report_attachments : "report_id"

  profiles {
    uuid id PK "= auth.users.id"
    text email
    text full_name
    text matric_number
    text role "student | admin"
    text student_category "krp | non_krp"
  }
  facilities {
    uuid id PK
    text name "e.g. Badminton Court 1"
    text category "Badminton | Snooker | Dart | Ping Pong"
    numeric krp_price "RM per hour"
    numeric non_krp_price "RM per hour"
    bool is_active
  }
  time_slots {
    uuid id PK
    uuid facility_id FK
    date slot_date "KL calendar date"
    time start_time "KL wall clock"
    time end_time
    bool is_available "false = closed by admin"
    uuid closure_batch_id
  }
  bookings {
    uuid id PK
    text booking_reference "KRP-<uuid>"
    uuid user_id FK
    numeric total_amount "RM, server-calculated"
    text status
    timestamptz payment_deadline "created + 10 min"
    text customer_category "copied from profile"
    uuid checkout_request_id "idempotency key"
    bool is_demo
    timestamptz confirmation_email_sent_at
  }
  booking_items {
    uuid id PK
    uuid booking_id FK
    uuid time_slot_id FK
    numeric price "RM for this hour"
    text status
  }
  payments {
    uuid id PK
    uuid booking_id FK
    text hitpay_payment_request_id "unique"
    text billplz_id "old payments only"
    numeric amount "RM"
    text status
    text payment_method
    text payment_gateway
    text transaction_reference
    timestamptz paid_at
  }
  refunds {
    uuid id PK
    text refund_reference "RF-..."
    uuid booking_id FK
    uuid payment_id FK
    numeric amount "RM"
    text status
    text refund_method
    text refund_channel
  }
  refund_events {
    uuid id PK
    uuid refund_id FK
    text previous_status
    text new_status
    uuid performed_by
  }
  reports {
    uuid id PK
    text report_reference
    uuid user_id FK
    text category
    bool is_refund_request
    text status
    text admin_response
    uuid reviewed_by
    timestamptz reviewed_at
  }
  report_attachments {
    uuid id PK
    uuid report_id FK
    text storage_path "bucket report-attachments"
  }
```

Other tables: `operating_schedules` (opening hours per day, used by `reserve_cart`) and
`facility_blocks` (management blocks; currently empty, admins close slots through
`time_slots.is_available` / `closure_batch_id` instead).

Key constraints that the rules below depend on:
- **One active claim per session:** unique index on `booking_items(time_slot_id)` where status is
  `pending_payment` or `confirmed` (`database/atomic_checkout.sql`). This is what makes double booking impossible.
- **One payment row per HitPay request, and one open HitPay payment per booking:** unique indexes on `payments` (`database/hitpay_payment.sql`).
- **One order per checkout attempt:** unique `(user_id, checkout_request_id)` (`database/atomic_checkout.sql`).

---

## 3. API contract

### 3.1 Edge Functions and booking backend

Edge Functions (`supabase/functions`):

| Function | Caller | Auth | Input | Output |
|---|---|---|---|---|
| `create-hitpay-payment` | App | User JWT | `{ bookingId, returnOrigin? }` | `200 { paymentUrl, paymentRequestId, bookingStatus, … }` · `401` not signed in · `404` not your booking · `409` not payable |
| `hitpay-payment-status` | App, booking backend | User JWT | `{ bookingId }` | `{ bookingStatus, paymentDeadline, lastAttempt, outcome }` |
| `refund-hitpay-payment` | Admin app | Admin JWT (`is_admin`) | `{ refundId }` | `200 { status: refunded }` · `202 { status: processing }` HitPay has not confirmed · `403` not an admin · `409` not allowed · `502` HitPay refused |
| `hitpay-webhook` | HitPay | `Hitpay-Signature` (HMAC-SHA256) | HitPay JSON | `200` · `401` bad signature · `500` could not be processed |

Booking backend (`krp_play/backend/app.js`):

| Method & path | Caller | Auth | Input | Output |
|---|---|---|---|---|
| `POST /api/cancel-payment/:bookingId` | App | User JWT, owner only | — | `200 { cancelled, status }` · `409` already paid · `502` HitPay could not be checked |
| `POST /api/resend-confirmation/:bookingId` | App/admin | User JWT, owner only | — | `{ result: sent\|already_sent\|not_confirmed }` (needs SMTP, SCRUM-18) |
| `GET /health` | Anyone | none | — | `{ ok: true }` |

### 3.2 Database functions (RPC)

| Function | Called by | Grant | Does |
|---|---|---|---|
| `reserve_cart(request_id, items, expected_total)` | App | `authenticated` | Validates sessions, derives price from category, creates `pending_payment` booking + items atomically; idempotent per `request_id` |
| `slot_availability(date)` | App | `authenticated` | Per-session status (`available`, `reserved`, `booked`, `closed`, `past`) with no other customer's data |
| `demo_pay_cart(...)` | App (demo mode only) | `authenticated` | Reserve + confirm with `is_demo = true` and payment `simulated_success`. **Not in the repo** (see §9) |
| `confirm_hitpay_payment(request, amount, currency, reference, paid_at, ref, method)` | Edge Functions, backend job | `service_role` | Locks, checks amount, records payment, confirms / late-confirms / opens refund in one transaction |
| `claim_` / `send_` / `finish_hitpay_refund(...)` | Edge Function | `service_role` | Check the refund and the paid amount, lock it, then save HitPay's answer. Once sent, the app cannot change the refund |
| `expire_unpaid_bookings()` | Backend job | `service_role` | Expires holds past `payment_deadline` and releases their items |
| `preview_session_closure(facility, date, start_times)` | Admin app | `authenticated`, admins only | Reads the bookings and refund total that closing would affect. Changes nothing |
| `close_previewed_sessions(facility, date, start_times, reason, seen_item_ids)` | Admin app | `authenticated`, admins only | Closes only if the affected bookings are still those the admin saw, then records who, when and why in `session_closures` |
| `review_report(report_id, new_status, response, seen_reviewed_at)` | Admin app | `authenticated`, admins only | Saves status, response, reviewer and time for a student report (see [admin-report-review.md](admin-report-review.md)) |

### 3.3 Direct table access from the app
Students may **read** their own `bookings`, `booking_items` and `payments` (RLS), read `facilities`,
and update only `full_name`, `phone_number` and `matric_number` on their own profile.
The student report screens insert and list the user's own `reports` (RLS in `database/report_review.sql`).
Admin screens currently read and write `bookings`, `refunds`, `refund_events` and `time_slots`
directly through admin RLS policies (see §9). They read `reports`, but change them only through `review_report`.

---

## 4. Data rules

### 4.1 Identity
| Thing | Rule |
|---|---|
| User | `profiles.id` = Supabase `auth.users.id`. Created once at registration, self-only, role forced to `student` |
| Role | `student` or `admin`. Never settable from the app |
| Booking | `id` (uuid) internally; `booking_reference` = `KRP-<uuid>` shown to users and sent to HitPay |
| Payment | `hitpay_payment_request_id` links to the HitPay request (unique); `transaction_reference` = HitPay payment id. `DEMO-…` = demo mode. `billplz_id` and `TEST-…` appear only on old Billplz payments |
| Refund | `refund_reference` = `RF-<6 chars>` (admin closure) or `RF-LATE-<8 chars>` (late payment) |

### 4.2 Category and price
- `student_category` is `krp` or `non_krp`, chosen at registration and **read-only** afterwards.
- Price per hour comes from `facilities.krp_price` / `non_krp_price`. Current rates: Badminton RM6/8, Snooker RM10/12, Dart RM3/5, Ping Pong RM4/6.
- `reserve_cart` calculates every item price and `total_amount` on the server. The app's `expected_total` is only compared, to detect price changes (`PRICE_CHANGED`); it is never stored.
- The category at booking time is copied to `bookings.customer_category`, so later profile changes do not reprice old bookings.

### 4.3 Money
- Stored as `numeric` **ringgit** (e.g. `6.00`) in `facilities`, `booking_items.price`, `bookings.total_amount`, `payments.amount`, `refunds.amount`.
- HitPay uses ringgit. Amounts are compared as integer **cents**: `round(amount * 100)`.
- A paid webhook must match `round(payments.amount * 100)` exactly, or it is rejected as `amount_mismatch`.

### 4.4 Time (Asia/Kuala_Lumpur display rules)
- **Instants** (`created_at`, `paid_at`, `payment_deadline`, `updated_at`, …) are `timestamptz`, stored in UTC.
- **Sessions** are `time_slots.slot_date` + `start_time`/`end_time` = **KL wall-clock** (no time zone). One session = one hour.
- Server comparisons convert sessions to instants with `(slot_date + start_time) at time zone 'Asia/Kuala_Lumpur'`
  ("today", "is this session in the past", 30-day booking window).
- **Display rule:** every date/time shown to users is in KL time (UTC+8), formatted `d/M/yyyy` and `h:mm AM/PM`
  (e.g. `25/11/2026 9:00 PM`). Session times are shown as stored; instants must be converted to UTC+8 before display.
- Hold length is 10 minutes from reservation, enforced by `payment_deadline` on the server.

---

## 5. State dictionary and allowed transitions

"Who" = the only component allowed to make that change.

### 5.1 Booking (`bookings.status`)

```mermaid
stateDiagram-v2
  [*] --> pending_payment: reserve_cart (app RPC)
  [*] --> confirmed: demo_pay_cart (demo only, is_demo)
  pending_payment --> confirmed: paid on time (backend)
  pending_payment --> expired: deadline passed (backend job / reserve_cart)
  expired --> confirmed: late payment, sessions still free (backend)
  confirmed --> closed: admin closes the slot
  closed --> refunded: admin completes refund
  confirmed --> refunded: admin completes refund
```

| State | Meaning | Slots held? | Entered by |
|---|---|---|---|
| `pending_payment` | Reserved, 10-minute hold, waiting for HitPay | Yes | `reserve_cart` |
| `confirmed` | Paid (or demo) | Yes | `confirm_hitpay_payment`, `demo_pay_cart` |
| `expired` | Hold ended without payment | No | `expire_unpaid_bookings`, `reserve_cart` |
| `closed` (stored today as `Closed (<reason>)`) | Admin closed the session; refund needed | No | Admin (`manage_slots.dart`) |
| `refunded` (stored today as `Refunded`) | Money returned | No | Admin (`refunds.dart`, `manage_slots.dart`) |

Not allowed: `expired → pending_payment` (check out again instead); `confirmed → expired`; any change by a student.

### 5.2 Booking item (`booking_items.status`)
Follows its booking: `pending_payment → confirmed | expired`, `expired → confirmed` (late, only if the session is free).
Only `pending_payment` and `confirmed` count as holding the session (unique index).

### 5.3 Payment (`payments.status`)

| State | Meaning | Entered by |
|---|---|---|
| `creating` / `unknown` | HitPay checkout being created, or not yet known to exist | `claim_hitpay_checkout`, `mark_hitpay_checkout_unknown` |
| `pending` | HitPay checkout open, not paid | `link_hitpay_request` |
| `review` | HitPay's answer does not match the booking; needs a person | `mark_hitpay_review`, `confirm_hitpay_payment` |
| `failed` / `abandoned` / `cancelled` | Not paid | `record_hitpay_failure`, `abandon_hitpay_checkout`, booking backend |
| `paid` | Read from HitPay itself. **Final** | `confirm_hitpay_payment` |
| `simulated_success` | Demo mode only, no money | `demo_pay_cart` |

A paid payment is never undone, even if its booking cannot be honoured; a refund is opened instead.
`payment_method`: `awaiting_method` until HitPay reports it, then e.g. `card`. `payment_gateway`: `hitpay`, `prototype_demo` (old payments: `billplz`).

### 5.4 Refund (`refunds.status`)

```mermaid
stateDiagram-v2
  [*] --> awaiting_action: admin closure / late payment
  awaiting_action --> processing: older records only, no longer used in the app
  awaiting_action --> refunded: admin, with manual_remark
  processing --> refunded: admin, with manual_remark
  awaiting_action --> failed: admin, with failure_reason
  processing --> failed: admin, with failure_reason
  failed --> refunded: admin, with manual_remark
```
Every change writes a `refund_events` row (`previous_status`, `new_status`, `performed_by`).
Completing a refund sets the booking to `refunded` only when no session in it is still on and no other refund for it is waiting. Refunds are paid back by hand; how they were paid is saved in `manual_remark` (e.g. `Cash`) and the proof photo in `proof_path` (private bucket `refund-proofs`). See [refund-policy.md](refund-policy.md).

### 5.5 Report (`reports.status`)
`submitted → (under_review) → resolved | rejected` (admin; the review step is optional). Students create reports; only admins change status, through `review_report`. Closing a report needs a response, and `resolved` / `rejected` are final.
`category`: `facility_problem`, `payment_issue`, `booking_issue`. `is_refund_request` flags refund claims.

---

## 6. Server controls price and payment success

| Rule | Where it is enforced | Evidence |
|---|---|---|
| App cannot set the price | `reserve_cart` derives price from category + `facilities` | `database/tests/checkout.test.mjs` (price tampering) |
| App cannot set the amount paid | `claim_hitpay_checkout` reads `bookings.total_amount`; the app never sends an amount | SCRUM-77 (backend README) |
| App cannot mark anything paid | No student write grants on `bookings`/`booking_items`/`payments` | `database/atomic_checkout.sql` grants |
| Only HitPay can confirm | Signature, then the request is read again from HitPay, then `confirm_hitpay_payment` checks amount, currency and reference | `database/tests/hitpay_payment.test.mjs` |
| Redirect is not proof | The result page asks `hitpay-payment-status` | `payment_result_test.dart` |
| Late payment cannot take someone else's session | Unique active-slot index; refund opened instead | SCRUM-80 |

---

## 7. Migrations

Supabase CLI migrations are **not** set up yet. Schema changes are reviewed SQL files in `database/`,
run by hand in **Supabase → SQL Editor**, in this order:

| Order | File | Re-runnable? |
|---|---|---|
| 1 | `database/atomic_checkout.sql` | **No**: one-time; aborts on legacy data (see atomic-checkout.md) |
| 2 | `database/hitpay_payment.sql` | **No**: run once, as one transaction |
| 3 | `database/confirm_payment.sql` | Yes |
| 4 | `database/student_category.sql` | Yes |
| 5 | `database/report_review.sql` | Yes |
| 6 | `database/refund_proof.sql` | Yes |
| 7 | `database/hitpay_refund.sql` (after `hitpay_payment.sql`) | Yes |
| 8 | `database/closure_preview.sql` (needs `krp_play/database/admin_session_closure.sql`) | Yes |

Rules for new changes:
1. Write the change as a new file in `database/`, named after what it does, with the Jira key in a comment.
2. Prefer re-runnable SQL (`if not exists`, `create or replace`).
3. Commit the file **in the same PR** as the code that needs it, and say in the PR that it must be run.
4. Never change tables only in the dashboard. Several existing objects exist only in Supabase (see §9).
5. When the team adopts the Supabase CLI, copy these files into `supabase/migrations/` in the same order.

## 8. Test data

| Level | Approach |
|---|---|
| Database | `database/tests/checkout.test.mjs` + `fixture.sql` build a minimal schema in an **empty, disposable** PostgreSQL database and test checkout with two connections. It refuses to run on a non-empty database. Never point it at the hosted project. |
| Backend | `npm test` in `krp_play/backend` (no network), plus manual payments in the HitPay **sandbox** with test cards. |
| App | `flutter test` widget tests with a fake `BookingService` (`test/support/checkout_fake.dart`); no network. |
| Demo data | Demo-mode bookings have `is_demo = true` and payments `simulated_success` / `DEMO-…`. Exclude them from real reports. |
| Accounts | Use dedicated test student accounts (one `krp`, one `non_krp`) and one admin. Never use real student data in tests. |

---

## 9. Open items (not yet following the rules above)

These are known gaps, recorded so the team can agree how to fix them. None is fixed by this document.

| # | Gap | Proposal |
|---|---|---|
| 1 | Booking statuses are mixed case: `Closed (Maintenance)`, `Refunded` vs `confirmed`, `expired` | Store lowercase `closed` / `refunded`; keep the reason in `admin_note` |
| 2 | Admin screens write `bookings`, `refunds`, `refund_events` directly from Flutter | Move these changes into backend endpoints or `security definer` functions, as `atomic-checkout.md` intends |
| 3 | `demo_pay_cart`, `refunds`, `refund_events`, `bookings.confirmation_email_sent_at` and the table definitions of `reports` and `report_attachments` exist only in Supabase, not in `database/` | Export their SQL into `database/` files |
| 4 | Flutter shows instants with `toLocal()`, i.e. in the **device's** time zone | Convert to UTC+8 explicitly in one shared formatter |
| 6 | `bookings.facility_name`, `booking_date`, `start_time` duplicate data that lives in `booking_items → time_slots` (used by admin closures) | Use items/slots only, then drop the columns |
| 8 | 5 widget tests in `atomic_checkout_test.dart` fail since `FacilitiesScreen` uses `Supabase.instance` directly (SCRUM-43) | Inject the Supabase client so tests can fake it |
| 9 | `facility_blocks` is unused while admins close slots via `time_slots` | Choose one mechanism |
