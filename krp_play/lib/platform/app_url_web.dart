import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:web/web.dart' as web;

void configureAppUrl() => usePathUrlStrategy();

Uri currentAppUri() => Uri.base;

void clearPaymentReturnUrl() {
  final origin = web.window.location.origin;
  web.window.history.replaceState(null, '', '$origin/');
}
