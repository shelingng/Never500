import 'dart:js_interop';

import 'package:web/web.dart' as web;

@JS('krpForegroundPush')
external void _show(JSString id, JSString title, JSString body);

void showForegroundPush(String id, String title, String body) {
  try {
    _show(id.toJS, title.toJS, body.toJS);
  } catch (_) {
    // In-app inbox remains available if the browser cannot display a banner.
  }
}

void showBrowserNotification(String title, String body) {
  try {
    if (web.Notification.permission == 'granted') {
      web.Notification(title, web.NotificationOptions(body: body));
    }
  } catch (_) {
    // The in-app message is still visible if browser notifications fail.
  }
}
