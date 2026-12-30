# Final evidence and AI-use record (SCRUM-70, REL-04)

Code version: `main` at commit `06da0ed` (30 Dec 2026).
Repository: https://github.com/shelingng/Never500
Drafted with AI assistance. Each member checks and confirms their own section (section 7).

## 1. Architecture and ERD

[architecture.md](architecture.md) (SCRUM-33):

- Section 1: components (Flutter app, Supabase, Edge Functions, HitPay sandbox, optional Node backend, Firebase push)
- Section 2: ERD
- Sections 3 to 5: API contract, data rules, booking and payment states

Related: [requirements-traceability.md](requirements-traceability.md) (SCRUM-29), [atomic-checkout.md](atomic-checkout.md), [refund-policy.md](refund-policy.md).

## 2. Test results

| What | Result | Where |
|---|---|---|
| Flutter automated tests | 223 pass, 29 Dec 2026 | `cd krp_play`, `flutter test` |
| Database tests (cancel pending booking, booking window) | 4/4 and 2/2 pass, 23 Dec 2026 | `database/tests` |
| Two students booking the same session (A07) | Not run: needs a real PostgreSQL | [qa-plan.md](qa-plan.md) |
| Manual tests and defect log | See the M and D tables | [qa-plan.md](qa-plan.md) (SCRUM-61) |
| Screen size, contrast, keyboard, network, load limits | Results, fixes and limits | [usability-performance-check.md](usability-performance-check.md) (SCRUM-65) |

We do not claim the app supports hundreds of users. No load test was run.

## 3. Stakeholder feedback

| Date | From | Feedback | Status |
|---|---|---|---|
| ____ | Lecturer | A complaint not handled for 7 days should be labelled **Urgent**, so admins notice it | Not done yet. Planned |
| ____ | Lecturer | Rename "Report" to "Complaint" for students and admins; "report" sounds odd | Not done yet. Planned |
| ____ | KRP | (add when received) | |

## 4. Screenshots

Each screenshot file name starts with the date it was taken, for example `2026-12-14_M04_offline.png`,
and is listed under the sprint it was taken in. Do not use a new screenshot as evidence for an older sprint.

## 5. Contributions

From the git history of `main`. Pull request links: `https://github.com/shelingng/Never500/pull/<number>`.
Each member checks their own row.

| Member | Main work (Jira) | Pull requests | Example commits |
|---|---|---|---|
| Chan Siew Ching | Payment backend and HitPay (SCRUM-17, 76 to 80), architecture and ERD (SCRUM-33), booking history (SCRUM-48), reports and refunds (SCRUM-32, 51, 75, 91), usability checks (SCRUM-65) | #10, #11, #24, #26, #38, #41 to #52, #61 to #63, #69 to #71, #74, #90 to #93, #95 | `469bffd`, `af9702b`, `398b983`, `45f8821`, `e880643`, `67ad600` |
| Tan Jia Yie | Flutter setup and CI (SCRUM-67), admin pages, checkout and cart (SCRUM-15, 39, 44, 46, 72), admin notifications (SCRUM-19), dashboard (SCRUM-49), refund history (SCRUM-55), mobile web app (PWA) and mobile layout | #3, #4, #6, #14 to #23, #27 to #31, #53 to #60, #75, #76, #82, #83, #88, #89, #94, #96, #97 | `707c2a2`, `942d8c5`, `3f83b17`, `412de7a`, `c08e12e`, `20fe0a5` |
| Ng She Ling | Supabase setup, sign up and log in, admin pages and slot closures (SCRUM-30, 35, 42, 43, 47), student push notifications and inbox (SCRUM-21, 52, 59), strong passwords (SCRUM-92) | #32 to #35, #37, #39, #77 to #81, #98 | `e09dd37`, `2b0902f`, `12be47a`, `3a26e21`, `e98a26b`, `0489197` |
| Looi Yu Xiang | First booking UI, availability and sign-up errors (SCRUM-14, 15, 37), requirements and QA plan (SCRUM-29, 61), reports and profile (SCRUM-36, 56, 57, 58) | #12, #13, #64 to #68, #84 to #87 | `8bf6574`, `19b2dc1`, `d1fa534`, `9375958`, `8cc07d4`, `ab26479` |
| Adrian Syahirin | HitPay sandbox payment and return flow | #72, #73 | `fe29b36`, `3c4086f` |

## 6. Responsible AI use

### How the team used AI (all members)

1. AI was asked for code or a draft for one Jira ticket at a time.
2. The member read it, found where it belongs in the project, and added it.
3. The member ran the app and tests, and checked the result against the ticket.
4. When it did not work or looked wrong, the member described the problem and fixed it, with or without AI.
5. A teammate reviewed and merged the pull request.

AI was **not** used for, and could not do, the work below. The team did it by hand:

- creating and managing the Supabase project, running SQL in the Supabase SQL Editor
- testing APIs in Postman
- the HitPay sandbox account and test payments
- Jira tickets and sprint planning
- GitHub pull requests, reviews and merges (every member)
- testing the app by hand in the browser and on phones
- meetings with the lecturer and KRP, and team decisions

No passwords, API keys or student data were given to AI.

### Per member

Same format for everyone. Each member edits their own row to match what they actually did.

| Member | What AI helped with | Done by the member, without AI | How it was checked |
|---|---|---|---|
| Chan Siew Ching | Code, SQL and docs for payment, booking history, reports and refunds | Tested the payment API in Postman, HitPay sandbox payments, ran SQL in Supabase | Ran the app and tests, teammate review before merge |
| Tan Jia Yie | Code for admin pages, checkout, notifications and dashboard | Managed Jira tickets and sprints, set up GitHub CI checks | Ran the app and tests, teammate review before merge |
| Ng She Ling | Code for sign up, admin pages, slot closures and push notifications | Set up and managed the Supabase project | Ran the app and tests, teammate review before merge |
| Looi Yu Xiang | Code for booking UI, reports and profile; QA plan draft | Ran the manual tests and recorded the results | Ran the app and tests, teammate review before merge |
| Adrian Syahirin | Code for the HitPay checkout | HitPay sandbox test payments | Ran the app, teammate review before merge |

## 7. Member confirmation

Each member fills in their own line: "I have checked my rows in sections 5 and 6 and they are correct."

| Member | Date | Confirmed |
|---|---|---|
| Chan Siew Ching | | |
| Tan Jia Yie | | |
| Ng She Ling | | |
| Looi Yu Xiang | | |
| Adrian Syahirin | | |
