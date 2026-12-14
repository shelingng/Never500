# Requirements and traceability (SCRUM-29)

Maps each core requirement to its Jira key and evidence. Jira status is as read on **14 Dec 2026**;
Jira stays the source of truth. Drafted with AI assistance from the sources below; owner review: **pending**.

## 1. Sources

| ID | Source | Used here? |
|---|---|---|
| S1 | Project proposal, as summarised in [README.md](../README.md) | Yes |
| S2 | Booking rules shown to students in the app (`facility_info_screen.dart`) | Yes |
| S3 | [architecture.md](architecture.md), [atomic-checkout.md](atomic-checkout.md) and the SQL files | Yes |
| S4 | Jira backlog | Yes |
| S5 | KRP interview notes | **Not in the repo: to be added** |
| S6 | Lecturer's prototype requirements and sprint workbook | **Not in the repo: to be added** |

Until S5 and S6 are added, nothing here should be read as confirmed by KRP or the lecturer.

## 2. Core requirements

| ID | Requirement | Source | Jira | Jira status | Evidence |
|---|---|---|---|---|---|
| R01 | Students register and sign in | S1 | SCRUM-12, 23, 37 | Done, Done, In Progress | `signup_error_test.dart` |
| R02 | Only administrators reach admin functions | S1 | SCRUM-13, 35, 62 | Done, Done, To Do | Role check in `main.dart` |
| R03 | Show facility information, photos and location | S1 | SCRUM-40, 41 | Done | `facility_info_screen.dart` |
| R04 | Show live availability; taken sessions cannot be chosen | S1 | SCRUM-14, 43, 81 | Done, Done, To Do | `availability_service_test.dart`, `calendar_recovery_test.dart` |
| R05 | Only valid sessions can be chosen | S2, S3 | SCRUM-44 | Done | `session_selection_test.dart` |
| R06 | Book several facilities or sessions in one order | S1 | SCRUM-16 | Done | [cart-review-evidence.md](cart-review-evidence.md) |
| R07 | Two students can never hold the same session | S1, S3 | SCRUM-15, 45, 63 | Done, Done, To Do | `database/tests/checkout.test.mjs` |
| R08 | The whole cart is reserved, or nothing is | S3 | SCRUM-45 | Done | [cart-checkout-evidence.md](cart-checkout-evidence.md) |
| R09 | Unpaid holds end after 10 minutes; owner can resume or cancel | S3 | SCRUM-15, 46, 47 | Done | `checkout_recovery_test.dart`, `backend/test/cancel_booking.test.js` |
| R10 | Price follows the stored student category | S3 | SCRUM-38 | Done | `student_category_test.dart` |
| R11 | Payment is confirmed by the server, not the app | S1, S3 | SCRUM-17 | Done | [backend README](../krp_play/backend/README.md) |
| R12 | Student receives a booking confirmation | S1 | SCRUM-18 | Done | Backend confirmation email |
| R13 | Student sees booking history | S1 | SCRUM-48 | Done | `booking_history_test.dart` |
| R14 | Admin sees reservations and payments | S1 | SCRUM-20, 42 | Done | `admin_reservations_test.dart` |
| R15 | Admin sees dashboard totals | S1 | SCRUM-49 | In Progress | - |
| R16 | Admin closes and reopens sessions | S1 | SCRUM-51, 52, 53 | To Do | `database/admin_session_closure.sql` exists in `krp_play` |
| R17 | Refunds after a management closure | S1, S2 | SCRUM-31, 32, 54, 55 | Done, To Do, In Progress, In Progress | - |
| R18 | Students report problems with photos; admin responds | S1 | SCRUM-30, 22, 56, 57, 58 | Done, then To Do | - |
| R19 | Notify admins and students of booking events | S1 | SCRUM-19, 59 | In Progress, To Do | - |
| R20 | Student updates permitted profile details | S1 | SCRUM-36 | To Do | - |

## 3. Suggestions, not core requirements

Kept apart so they are not mistaken for agreed scope.

| Suggestion | Jira | Why it is separate |
|---|---|---|
| 30-minute session reminder | SCRUM-21 | Titled "Optional" in Jira |
| Admin records walk-in bookings | SCRUM-50 | Titled "if KRP requires them" in Jira |

## 4. Contradictions and open questions

| ID | What conflicts | Who decides | Status |
|---|---|---|---|
| Q01 | Rule 1 in the app says **2 consecutive hours per day**. `reserve_cart` limits each cart item to 2 sessions but allows up to 12 items, and has no daily limit, so one student can book more | KRP | Open |
| Q02 | README says students can cancel "according to booking policies"; the app says students cannot cancel. SCRUM-47 allows cancelling an **unpaid** booking only | KRP, SCRUM-32 | Open |
| Q03 | The 10-minute hold, starting at Pay Now, is implemented, but SCRUM-15 says it needs KRP/team agreement | KRP + team | Open |
| Q04 | README says eligible UTM students are verified. Sign-up only checks that the email contains `@`, not a UTM address | KRP + team | Open |
| Q05 | README lists the gym as a supported facility, but the booking screen offers only badminton, ping pong, snooker and darts | KRP | Open |
| Q06 | Opening hours are in two places: the `operating_schedules` table and a fixed list in `availability_session_items.sql`. Changing one does not change the other | Team | Open |
| Q07 | SCRUM-30 (reports) is Done while SCRUM-56 and 57 (save reports and photos) are To Do, although `createReport` already saves both | Team | Open |
| Q08 | README promises that admins can add, edit and remove facilities. No Jira story was found for this | Team | Open |
