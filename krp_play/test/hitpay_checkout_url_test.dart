import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/services/booking_service.dart';

void main() {
  const accepted = [
    'https://checkout.sandbox.hit-pay.com/payment-request/@biz/abc/checkout',
    'https://securecheckout.sandbox.hit-pay.com/payment-request/@biz/abc/checkout',
    'https://checkout.sandbox.hit-pay.com/',
    'https://securecheckout.sandbox.hit-pay.com',
  ];

  const rejected = [
    'http://checkout.sandbox.hit-pay.com/payment-request/abc',
    'http://securecheckout.sandbox.hit-pay.com/payment-request/abc',
    'https://checkout.hit-pay.com/payment-request/abc',
    'https://securecheckout.hit-pay.com/payment-request/abc',
    'https://api.hit-pay.com/v1/payment-requests/abc',
    'https://api.sandbox.hit-pay.com/v1/payment-requests/abc',
    'https://checkout.sandbox.hit-pay.com.evil.com/payment-request/abc',
    'https://securecheckout.sandbox.hit-pay.com.evil.com/pay',
    'https://evil.checkout.sandbox.hit-pay.com/payment-request/abc',
    'https://notcheckout.sandbox.hit-pay.com/payment-request/abc',
    'https://checkout.sandbox.hit-pay.com.sandbox.hit-pay.com/pay',
    'https://user:pass@checkout.sandbox.hit-pay.com/payment-request/abc',
    'https://user:pass@securecheckout.sandbox.hit-pay.com/payment-request/abc',
    'https://example.com/checkout.sandbox.hit-pay.com',
    'https://checkout.sandbox.hit-pay.co/pay',
    '',
  ];

  test('accepts both exact HitPay sandbox checkout hostnames', () {
    for (final url in accepted) {
      expect(BookingService.isSandboxCheckoutUrl(url), isTrue, reason: url);
    }
  });

  test('rejects production, insecure, and deceptive checkout hosts', () {
    for (final url in rejected) {
      expect(BookingService.isSandboxCheckoutUrl(url), isFalse, reason: url);
    }
  });
}
