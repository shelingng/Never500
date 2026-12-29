# QA plan and defect workflow (SCRUM-61)

Tests the requirements in [requirements-traceability.md](requirements-traceability.md).
Developers still test their own work; this plan does not replace that.
Drafted with AI assistance. **Manual results must be filled in by the person who ran the test.**

## 1. Environments and accounts

| Item | Use |
|---|---|
| Automated app tests | `cd krp_play`, then `flutter test` (fake services, no network) |
| Automated backend tests | `npm --prefix krp_play/backend test` |
| Database tests | `database/tests/`, on an **empty, disposable** PostgreSQL only |
| Manual app tests | Chrome with the HitPay **sandbox** (no real money) |
| Screen sizes | Desktop 1366 x 768 and phone 390 x 844 |
| Accounts | Student A (`krp`), Student B (`non_krp`), one admin. Test accounts only; never write passwords here |

## 2. Test cases

Result: **Pass**, **Fail** or **Not run**. For manual tests add the date, your name and a screenshot link.

### Automated

| ID | Req | Expected result | Evidence | Result |
|---|---|---|---|---|
| A01 | R01 | Closing the screen during sign-up does not crash; the error is logged without personal details | `signup_error_test.dart` | Pass, 14 Dec 2026 |
| A02 | R04 | A failed availability request shows an error, not free courts | `availability_service_test.dart` | Pass, 14 Dec 2026 |
| A03 | R04 | The calendar recovers by itself after a reconnect | `calendar_recovery_test.dart` | Pass, 14 Dec 2026 |
| A04 | R05 | Sessions outside opening hours cannot be added | `session_selection_test.dart` | Pass, 14 Dec 2026 |
| A05 | R09 | Cancelling never releases sessions that were just paid | `backend/test/cancel_booking.test.js` | Pass, 14 Dec 2026 |
| A06 | R09 | Reopening an unfinished order does not reserve or charge twice | `checkout_recovery_test.dart` | Pass, 14 Dec 2026 |
| A07 | R07, R08 | Two connections: one winner, and the losing cart rolls back | `database/tests/checkout.test.mjs` | Not run in this round (needs PostgreSQL) |
| A08 | QA-05 | Main student screens fit phone and desktop sizes; colours readable; keyboard works | `screen_sizes_test.dart`, `contrast_test.dart`, see [usability-performance-check.md](usability-performance-check.md) | Pass, 29 Dec 2026 |

### Manual

| ID | Req | Steps | Expected | Actual | Result | Date / tester / evidence |
|---|---|---|---|---|---|---|
| M01 | R01 | Register a new student | Account is created and the home page opens | Account created, home page opened, and Profile showed the details entered. No crash seen. Letters were accepted as a phone number, see D08 | Pass, with D08 | 14 Dec 2026 / Looi Yu Xiang / screenshots to be attached to PR 66 |
| M02 | R01 | Register again with the same email and a wrong password | Clear message; no second account | Sign-up rejected (422), not signed in. Message: "Email or password is incorrect. New here? Please register first." The wording is confusing, see D07 | Pass, with D07 | 14 Dec 2026 / Looi Yu Xiang / screenshot to be attached to PR 66 |
| M03 | R02 | Sign in as a student, then as an admin | Student sees the student app only; admin sees the dashboard | | Not run | |
| M04 | R04 | Open the calendar, then turn the network off | Error appears and Add to cart is disabled | Chrome set to Offline: "Availability could not be loaded. Please retry." shown, both courts Unavailable, Add to cart disabled | Pass | 14 Dec 2026 / Looi Yu Xiang / screenshots to be attached to PR 64 |
| M05 | R04 | Turn the network back on without refreshing | Courts load again within about 10 seconds | Error cleared, both courts Available again, and Court 01 could be added to the order | Pass | 14 Dec 2026 / Looi Yu Xiang / screenshots to be attached to PR 64 |
| M06 | R04 | A reserves a session while B has the same date open | B sees it as unavailable | | Not run | |
| M07 | R07 | A and B both have the same session in their cart and press Pay Now together | Exactly one gets a booking; the other sees a clear message | | Not run | |
| M08 | R08 | B's cart has one free and one taken session; press Pay Now | Neither is reserved; only the taken one leaves the cart | | Not run | |
| M09 | R09 | Reserve, do not pay, wait 10 minutes | Booking shows expired and the session is free again | | Not run | |
| M10 | R09 | Reserve, then cancel the payment | Booking is cancelled and the session is free | | Not run | |
| M11 | R10 | Compare a badminton price as A and as B | A sees RM6, B sees RM8 | | Not run | |
| M12 | R11 | Pay successfully in the sandbox | Booking becomes confirmed | | Not run | |
| M13 | R11 | Choose a failed payment in the sandbox | Booking is not confirmed | | Not run | |
| M14 | R13 | Open booking history after M12 | Date, time, total and status are correct | | Not run | |
| M15 | R14 | Find the M12 booking as admin | Same details as the student sees | | Not run | |
| M16 | R18 | Submit a report with a photo | Report is in the student's history and visible to admin | | Not run | |
| M17 | R04, R06 | Repeat M06 and M10 at phone size | Nothing is cut off and all buttons work | | Not run | |

## 3. Defect workflow

1. **Report:** steps, expected result, actual result, screenshot and severity.
2. **Assign:** add it to Jira as a Task with the `defect` label (this project has no Bug type).
3. **Fix:** in a branch, with a test where possible, reviewed by a teammate.
4. **Retest:** the tester repeats the original steps. Only then is it closed.

| Severity | Meaning |
|---|---|
| High | Wrong booking, wrong payment, lost data or exposed data |
| Medium | A feature fails but there is a workaround |
| Low | Wording or appearance |

## 4. Defect log

| ID | Severity | Observed | Expected | Found by | Status |
|---|---|---|---|---|---|
| D01 | High | If payment is confirmed while the student cancels, the paid booking loses its sessions | Paid sessions are kept | Code review | Fixed, not merged. Automated retest passed; manual retest pending |
| D02 | High | If availability cannot be loaded, every court looks available | An error, with booking disabled | Code review | Fixed, not merged. Automated and manual retests (M04, M05) passed on 14 Dec 2026 |
| D03 | Medium | The original sign-up error is discarded, so failures cannot be diagnosed | Error type and code are logged, without personal details | Code review | Fixed, not merged. Automated retest passed. Manual retest on 14 Dec 2026 (Looi Yu Xiang): M02 logged the error code and status. Sign-up while offline showed "Unable to connect. Check your internet connection and try again." and did not crash, but logged `code: null, status: null`, so the log does not say it was a network error. No personal details in either log line |
| D04 | Medium | No daily limit on the server, although the rules say 2 hours per day | Depends on KRP's answer to Q01 | Code review | Open, waiting for Q01 |
| D05 | Low | The calendar refreshes every 3 seconds and drops the previous request. If every reply takes longer than 3 seconds, it may never update | Slow replies are still shown | Code review, not reproduced | Open |
| D06 | Low | The order bar shows "1 items" when there is one session | "1 item" | Manual test M05 | Open |
| D07 | Low | Registering with an email that already has an account, and a wrong password, says "New here? Please register first." although the user is already registering | A message that the account exists and to sign in instead | Manual test M02 | Open |
| D08 | Low | Sign-up accepts letters ("acac") as a contact number | Only a valid phone number is accepted | Manual test M01 | Open |
