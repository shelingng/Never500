# Cancellation and refund policy (SCRUM-32, updated by SCRUM-91)

**Status: updated, waiting for KRP approval.** The earlier version, with refunds paid by hand only, was approved.
Refunds through HitPay run in the **sandbox** only. No real money moves.

| Approved by | Role | Date | Evidence (message or meeting note) |
|---|---|---|---|
| | | | |

## Rules

| # | Question | Rule |
|---|---|---|
| 1 | Can a student cancel? | Yes, before paying. A paid booking cannot be cancelled by the student |
| 2 | A student paid but cannot come? | No refund |
| 3 | What happens to an unpaid booking? | It ends after 10 minutes or when the student cancels it. No money was taken, so there is no refund |
| 4 | When is there a refund? | When KRP closes a paid session, or when a payment arrives after the hold ended and the session is no longer free |
| 5 | How much? | The price of each closed session. Other sessions in the same booking stay booked. A late payment is refunded in full |
| 6 | How is it paid? | **Automatically through HitPay**, to the original payment method, as soon as the administrator closes the session |
| 7 | What if HitPay cannot do it? | The student is told the refund is delayed and to contact the KRP admin. The administrator tries HitPay again, or pays **by hand** by bank transfer, Touch 'n Go or cash |
| 8 | What if HitPay cannot refund the payment method? | The administrator pays it back by hand. This applies to **DuitNow QR**, which HitPay cannot refund, and to payments not made through HitPay |
| 9 | How long? | KRP sends every refund within 7 days after the refund record is created. The bank may need more time to show it |
| 10 | What must be recorded? | HitPay: the HitPay refund ID. By hand: how it was paid and a **photo** (a screenshot of the transfer, or a photo of the student receiving the cash). The app saves the admin and the time |
| 11 | Bank details? | Not stored in the app. They are only needed for a refund by hand. KRP hides the account number in the screenshot |
| 12 | Who sees the photo? | Only KRP administrators and the student who was refunded. The student must agree before a cash photo is taken |

Closing a session cannot be used to undo a refund: once HitPay has sent the money, it cannot be taken back, even if the session is opened again.

## What each person sees

| Situation | Admin | Student |
|---|---|---|
| Closed, HitPay not asked yet | To refund, **Refund with HitPay** | Refund coming, nothing to do |
| Payment too new for HitPay | To refund, and the app tries again | Refund coming, nothing to do |
| HitPay has not confirmed | Waiting for HitPay, **Check again** | Refund being processed |
| HitPay confirmed | Refunded, with the HitPay refund ID | Refunded to the original payment method |
| HitPay said no | HitPay refund failed and why, **Try HitPay again** or **Refund manually** | Refund delayed, contact the KRP admin (also a notification) |
| Paid by DuitNow, or not through HitPay | To refund, **Record refund** | Contact KRP |
| Paid back by hand | Refunded, with the photo | Refunded, with the photo |

## Steps for the admin
1. Close the session in Manage Slots. Check the students and the total first. HitPay refunds are sent right away.
2. Read the message: it says how many were refunded and how many need attention.
3. If HitPay failed, open Refund Management and use **Try HitPay again** or **Refund manually**.
4. If it says **Waiting for HitPay**, use **Check again**. The app blocks paying by hand until HitPay has answered, so nobody is paid twice.
5. For a refund by hand, ask for the student's account or meet them in person, pay, then record it with the photo.

## Setup
1. Run `database/refund_proof.sql` and then `database/hitpay_refund.sql` in **Supabase > SQL Editor**.
2. Deploy the function: `npx supabase functions deploy refund-hitpay-payment --project-ref <project-ref> --use-api`

Tests: `cd database/tests && npm install && npm run test:refunds && npm run test:hitpay-refund`

## Known limits
- HitPay refunds a payment only after confirming it, usually a day or two after the student paid. Until then the app tries again every 3 hours, but only while an admin has it open. After 4 days it counts as failed.
- HitPay does not return its fees, and the HitPay balance must cover the refund.
- If the admin's browser closes while refunds are being sent, the rest stay in Refund Management as **To refund**.
- Late payments (rule 4) are not sent automatically. An admin clicks **Refund with HitPay**.
- A refund made in the HitPay dashboard is recorded here only after an admin clicks **Refund with HitPay**. The app sees the money was already returned and does not send it again.
- The refund delayed notification appears in the app only, not as a push notification.
- The app asks for a photo, but the database does not enforce it.
- A saved photo cannot be replaced or deleted in the app. If it must be removed, do it in Supabase.
- Dashboard revenue does not subtract refunds.
