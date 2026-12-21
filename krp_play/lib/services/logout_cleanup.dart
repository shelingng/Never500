/// Turns notifications off for this device before signing out. A slow or failed
/// notification service must never keep someone signed in.
Future<void> cleanUpBeforeLogout(
  Future<void> Function() turnOffNotifications, {
  Duration limit = const Duration(seconds: 3),
}) async {
  try {
    await turnOffNotifications().timeout(limit);
  } catch (_) {}
}
