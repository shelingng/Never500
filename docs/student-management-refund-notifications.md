# KRP PLAY: student management-cancellation notifications

Apply after the Dec 18 SCRUM-19 bugfix patch. This change extends the existing
SCRUM-19 inbox; it leaves the separate legacy notifications table untouched.
The new database trigger only observes refund creation, never initiates payment,
refunds, cancellations or historical backfills. It checks the final transaction
state: a management-cancelled session, non-demo booking, a matching paid payment
and a persisted pending refund. One alert per refund, scoped to its owner.
Partial closures alert about a **session**, not the entire order. Existing
admin report and booking events remain scoped to admins.

Student: sign in, open bell, select Enable push and allow notification permission.
The notification opens My Bookings. It describes a refund request, not a completed
refund. Check the actual record for status. Foreground Chrome uses the service
worker after the inbox row has been verified; background Chrome uses FCM. Native
Android background push needs app installation and permission; iOS also needs
APNs and foreground options. Native Android foreground currently uses the inbox
snackbar. Web push on iOS requires a supported browser/web-app setup and permission.

## Tests
- From database/tests, with existing PGlite dependency installed:
  node student_management_refund_alerts.test.cjs
- From repository root: node supabase/functions/admin19-push/mock.test.mjs
- Flutter: flutter analyze and flutter test from krp_play.
- Chrome: use separate normal browser profiles, stable localhost port 8080 or
  HTTPS deployment. Enable push for each user. Switch tabs/background and test
  an authorized new test report or a management cancellation of a paid sandbox
  reservation; do not cancel actual student reservations for testing.
- Server: verify inbox, one matching recipient, no duplicate, no payment changes.
  Only after review and permission deploy admin19-push (existing one-time-ticket
  authorization, verify_jwt=false) and apply student_management_refund_alerts.sql
  on the existing SCRUM-19 schema. Do not rerun if already applied. No live
  deployment succeeded during preparation.

## Missing FCM credential
Use a dedicated service account in project krp-play with only FCM send
permission. Store its JSON as KRP_FCM_SERVICE_ACCOUNT in Supabase Edge Function
Secrets. Never commit the JSON, paste it into chat, or show it in screenshots.
An existing VAPID private key was exposed earlier: rotate the pair, update the
public VAPID key in AdminInbox/build configuration, and re-register devices.
