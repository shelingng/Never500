# Cancellation and refund policy (SCRUM-32)

**Status: approved.**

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
| 6 | Who approves and pays? | A KRP administrator |
| 7 | How is it paid? | **By hand** (Touch 'n Go, cash or bank transfer). The app and the payment gateway never send refunds |
| 8 | How long? | Within 7 days after the refund record is created |
| 9 | What must be recorded? | How it was paid and a **photo**: a screenshot of the Touch 'n Go or bank transfer, or a photo of the student receiving the cash. A note is optional. The app saves the admin and the time |
| 10 | Bank details? | Not stored in the app. The student contacts KRP after the closure. KRP asks for the account or meets the student in person, and hides the account number in the screenshot |
| 11 | Who sees the photo? | Only KRP administrators and the student who was refunded. The student must agree before a cash photo is taken |

## Setup
Run `database/refund_proof.sql` in **Supabase → SQL Editor** before using **Record refund**. It creates the private photo storage. Test: `cd database/tests && npm install && npm run test:refunds`.

## Steps for the admin
1. Close the session in Manage Slots. A refund record is created for each paid session.
2. The student contacts KRP. Ask for their account or meet them in person.
3. Open Refund Management and give the money back by hand.
4. Click **Record refund**, choose how it was paid, and attach the photo.
5. If it could not be paid, click **Payment failed, try again later** and write why. The refund can still be recorded later.

## What the student sees
- The same rules in the facility policy, booking confirmation and Refund status tab.
- On the booking card: why the session was closed, how much is paid back and by when. More details are under **My Bookings > Refund status**.

## Known limits
- The admin card shows the due date, but the app does not send reminders about the 7 days.
- The app asks for a photo, but the database does not enforce it, and nobody checks the photo automatically.
- A saved photo cannot be replaced or deleted in the app. If it must be removed, do it in Supabase.
- Dashboard revenue does not subtract refunds yet, and it also counts unpaid bookings. This belongs to the dashboard work (SCRUM-49).
- Moving to another payment gateway does not change this policy while refunds are manual.
