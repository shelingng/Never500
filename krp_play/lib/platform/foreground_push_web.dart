import 'dart:js_interop';

@JS('krpForegroundPush')
external void _show(JSString id, JSString title, JSString body);

void showForegroundPush(String id, String title, String body) {
  try {
    _show(id.toJS, title.toJS, body.toJS);
  } catch (_) {
    // In-app inbox remains available if the browser cannot display a banner.
  }
}
