# Usability and performance check (SCRUM-65, QA-05)

Checks screen sizes, readable status colours, keyboard use, photo dialogs,
slow or reconnecting network, and how many users at once.
Run on 29 Dec 2026 on branch `SCRUM-65-usability-checks`.
Drafted with AI assistance. **Manual results must be filled in by the person who ran the test.**

## 1. Results

| ID | Check | How | Result |
|---|---|---|---|
| U01 | Booking steps 1 to 4 and "waiting for payment" fit a small phone (320 x 640), a phone (390 x 844) and a desktop (1366 x 768) | `test/screen_sizes_test.dart`, with the real Roboto font | Pass after fix F02 |
| U02 | My Bookings, all four tabs, at the same three sizes | Same test | **Failed** on the small phone: the booking reference chip overflowed by 13 px. Pass after fix F01 |
| U03 | Refund status list and the Refunded box at the same three sizes | Same test | Pass |
| U04 | Photo dialogs (facility, report and refund proof photos) at the three sizes and a phone turned sideways (844 x 390) | Same test, same layout as the app's dialogs | Pass. The photo area shrinks on short screens, the Close button stays visible |
| U05 | Status colours and grey text are readable (WCAG AA: 4.5:1 for text, 3:1 for icons) | `test/contrast_test.dart` | **Failed** before fix F03: grey text 4.31 to 4.48, sidebar section label 3.64, unfinished refund step circle 2.48. Pass after the fix (lowest now 4.78) |
| U06 | A sport can be chosen with the keyboard only (Tab, then Enter) | `test/screen_sizes_test.dart` | Pass |
| U07 | Report photo thumbnails can be opened with the keyboard | Code check | **Failed**: they used `GestureDetector`, which cannot get keyboard focus. Fixed in F04 |
| U08 | Network off, then on again, on the booking calendar | Manual tests M04 and M05 in [qa-plan.md](qa-plan.md), automated test A03 | Pass (14 Dec 2026) |
| U09 | Slow network | Code review only | Known limit, see D05 in [qa-plan.md](qa-plan.md): the calendar refreshes every 3 seconds and drops the older request, so replies slower than 3 seconds may never show. Not fixed in this ticket |
| U10 | Two students book the same session at the same time | Database rule (one booking per session) and `database/tests/checkout.test.mjs` (A07) | The rule is in the database. A07 needs a real PostgreSQL and was **not run** in this round. Manual test M07 also not run yet |
| U11 | Many users at once | Not tested | No load test was run. See section 3 |

Manual checks still to do (fill in date, name and screenshot):

| ID | Steps | Expected | Result |
|---|---|---|---|
| U12 | Chrome, F12, device toolbar, iPhone SE (375 x 667). Book a session up to "waiting for payment", then open My Bookings and Profile | No yellow-black stripes, nothing cut off, all buttons can be pressed | Not run |
| U13 | Chrome at 1366 x 768. Same steps | Same | Not run |
| U14 | Use only Tab, Shift+Tab, Enter and Space to choose a sport, date and time, and add it to the order | Each step can be reached, and the focused item is visible | Not run |
| U15 | F12, Network, "Slow 3G". Open the booking calendar | Courts load or an error is shown. Note how long it takes | Not run |

## 2. Fixes in this ticket

| ID | Problem | Fix |
|---|---|---|
| F01 | Booking reference chip on My Bookings overflowed on a 320 px phone | The reference now shortens with "…" instead of overflowing. Tap still copies the full reference |
| F02 | The "View order" bar could overflow with a long total or large text | "View order" shortens first; the total always stays visible |
| F03 | Grey text, the sidebar section label and the refund step circle were below the contrast minimum | Slightly darker grey (`0xFF5F6E66`), lighter sidebar label (`0xFFA6BBB1`), darker circle (`0xFF7D8B84`) |
| F04 | Report photo thumbnails could not be opened with the keyboard | Changed to `InkWell`, which can be focused and opened with Enter |
| F05 | Pressing Enter after typing the password did nothing; the Login button had to be clicked | Enter moves to the next box, and on the last box it logs in (or signs up) |
| F06 | Three presses to reach HitPay ("Pay RM…", "Pay Now", "Proceed to Payment"), two of them called "Pay" | Step 3 button is now "Checkout · RM…". On web, Pay Now goes straight to HitPay; "Proceed to Payment" stays as a fallback |
| F07 | The full booking ID (36 characters) showed on the "Pay before" screen and the HitPay page | Both show the short reference, e.g. `KRP-A77825F0`. The full ID is still stored and sent to HitPay as the reference number, so payment matching is unchanged |

## 3. How many users at once: limits

**We do not claim the app supports hundreds of users.** No load test was run.

What is known:

- Double booking is blocked by the database, not by the app, so it holds however many students press Pay at the same moment. This has only been tested in code (A07), not yet with real users (M07).
- The app talks to Supabase directly. The limits are Supabase's: on the Free plan this is a small database and a limited number of live (realtime) connections. Each open booking page and inbox uses live updates, so check the plan's current limits on the Supabase dashboard before giving a number.
- The booking calendar asks the server every 3 seconds for each open page. More open pages means more requests.
- The optional Node backend is only used for booking reminders and emails; it is not needed for booking.

**Target: to be agreed by the team before any number is claimed.** Suggested target for the demo:
up to 20 students using the app at the same time, with two of them booking the same session.
After the team agrees, test it (for example 20 browser tabs, or a small script against a test project, never the live one) and record the result here.

## 4. Not covered

- Real phones (only browser sizes were checked).
- Screen readers.
- Admin pages at phone size (admins use a desktop).
