# Admin report review (SCRUM-75)

Parent: SCRUM-22. Depends on SCRUM-35, SCRUM-56 and SCRUM-57.

The admin Reports screen already existed (SCRUM-30). This change keeps its layout
and adds enforced rules, private photo links and a response the student can see.

## Setup
Run `database/report_review.sql` in **Supabase → SQL Editor** when this change is
released. It needs the existing `public.is_admin()` function and is safe to run again.
After it runs, the older admin screen can no longer save reviews.

## Rules and evidence

| Rule | Code | Test |
|---|---|---|
| Only the owner and admins read a report and its photo records | Policies in `database/report_review.sql` | `report_review.test.mjs`: owner and admin read |
| Only `review_report()` changes a report; admins only | Same file, section 2 | direct update refused; students cannot review |
| A submitted or under-review report can go to `under_review`, `resolved` or `rejected`; the last two are final | `review_report()`; `nextReportStatuses()` in `admin_reports_source.dart` | invalid transitions; final report is read-only |
| Reviewer and time come from the server | `auth.uid()`, `clock_timestamp()` | review saves server reviewer and time |
| Resolving or rejecting needs a response | `review_report()` and `user_reports.dart` | closing needs a response |
| Another admin's review is never overwritten | `p_seen_reviewed_at` | stale screen cannot overwrite |
| Photos open through private 10-minute links only | `photoUrl()` | web addresses refused; failed photos shown as failed |
| The student sees the saved status and response | `_reportCard` in `profile_sections.dart` | student sees the saved status and response |

A review never changes bookings, payments or refunds.

## How to run the tests
```
cd krp_play && flutter test
cd database/tests && npm install && npm run test:reports
```
The database tests use an in-memory PostgreSQL. They never connect to Supabase.

## Limitations
- Not yet tested against the hosted Supabase project. The live policies for photo files are unknown.
- Bucket privacy and student upload rules belong to SCRUM-57. If the bucket is still public, a photo can be opened by anyone who knows its path.
- After a page reload, students do not see their own photos again (SCRUM-57).
- Only the latest response is kept; there is no history (SCRUM-60).
- Students are not notified of a response; they see it when they open My reports (SCRUM-59).
- A final report cannot be reopened. The student submits a new one.
