import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../platform/app_url.dart';
import 'history_pages.dart';

import '../models/booking.dart';
import '../models/booking_order.dart';
import '../models/checkout_recovery.dart';
import '../models/student_report.dart';

typedef JsonMap = Map<String, dynamic>;

class ReportPhotoUpload {
  final String name;
  final Uint8List bytes;

  const ReportPhotoUpload({required this.name, required this.bytes});
}

class PaymentException implements Exception {
  final String message;
  const PaymentException(this.message);
  @override
  String toString() => message;
}

class BookingService {
  /// Tests pass their own [client]; the app uses the shared one.
  BookingService({SupabaseClient? client}) : _client = client;

  final SupabaseClient? _client;
  SupabaseClient get _supabase => _client ?? Supabase.instance.client;

  static const String reportBucket = 'report-attachments';

  static const String paymentBackendUrl = String.fromEnvironment(
    'PAYMENT_BACKEND_URL',
  );

  bool get usesRealPayment => paymentBackendUrl.isNotEmpty;

  // Only matters when a phone reaches the backend through ngrok. Free ngrok
  // shows browsers a warning page first; this header skips it.
  static const Map<String, String> _tunnelHeaders = {
    'ngrok-skip-browser-warning': 'true',
  };

  Future<bool> cancelPendingBooking(String bookingId) async {
    final session = _supabase.auth.currentSession;
    final userId = checkoutUserId;
    if (session == null || userId == null) {
      throw const PaymentException('Sign in to cancel a booking.');
    }

    if (usesRealPayment) {
      final base = paymentBackendUrl.replaceFirst(RegExp(r'/+$'), '');
      final http.Response response;
      try {
        response = await http
            .post(
              Uri.parse('$base/api/cancel-payment/$bookingId'),
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer ${session.accessToken}',
                ..._tunnelHeaders,
              },
            )
            .timeout(const Duration(seconds: 30));
      } catch (_) {
        throw const PaymentException(
          'Could not reach the payment server. Check that the backend and tunnel are running.',
        );
      }

      JsonMap body = {};
      try {
        body = JsonMap.from(jsonDecode(response.body) as Map);
      } catch (_) {}

      if (response.statusCode != 200) {
        throw PaymentException(
          body['error']?.toString() ??
              'Could not cancel payment (${response.statusCode}).',
        );
      }
      return true;
    }

    // No backend: ask HitPay first, so a booking already paid in another tab
    // is never cancelled. Then the database cancels it (students cannot
    // update bookings themselves). See database/cancel_pending_booking.sql.
    final check = await getHitpayPaymentStatus(bookingId);
    final blocked = cancelBlockReason(check);
    if (blocked != null) throw PaymentException(blocked);

    final String result;
    try {
      result = '${await _supabase.rpc(
        'cancel_my_pending_booking',
        params: {'p_booking_id': bookingId},
      )}';
    } catch (_) {
      throw const PaymentException(
        'Could not cancel the booking. Please try again.',
      );
    }
    return switch (result) {
      'cancelled' || 'expired' => true,
      'confirmed' => throw const PaymentException(
        'This booking is already paid and confirmed.',
      ),
      _ => throw PaymentException('Could not cancel the booking ($result).'),
    };
  }

  /// Why an unpaid booking must not be cancelled, from the HitPay status
  /// check. Null means nothing was paid. Same rule as the backend.
  static String? cancelBlockReason(Map<String, dynamic> status) {
    final outcome = status['outcome']?.toString();
    if (status['bookingStatus'] == 'confirmed') {
      return 'This booking is already paid and confirmed.';
    }
    if (outcome == 'refund_required') {
      return 'Payment was received but the booking could not be kept. A refund has been opened.';
    }
    const unpaid = {'pending', 'failed', 'expired', 'canceled', 'inactive'};
    if (outcome != null && !unpaid.contains(outcome)) {
      return 'Payment was received but needs checking. Please contact KRP.';
    }
    return null;
  }

  String? get checkoutUserId => _supabase.auth.currentUser?.id;

  /// Always constrain recovery by the authenticated owner as well as RLS.
  Future<CheckoutRecovery?> getCheckoutForRecovery({String? bookingId}) async {
    final userId = checkoutUserId;
    if (userId == null) return null;
    var query = _supabase
        .from('bookings')
        .select(
          '*, booking_items(price, status, '
          'time_slots(slot_date, start_time, end_time, facilities(name))), '
          'payments(status, payment_method, payment_gateway, '
          'transaction_reference, billplz_id, paid_at, amount)',
        )
        .eq('user_id', userId)
        .eq('is_demo', false);
    if (bookingId != null) query = query.eq('id', bookingId);
    final rows = await query
        .order('created_at', ascending: false)
        .order('id', ascending: false)
        .limit(1);
    if (checkoutUserId != userId) {
      throw StateError('Account changed while loading checkout.');
    }
    if (rows.isEmpty) return null;
    // Do not resurrect an older unpaid cart after a newer completed order.
    final status = rows.first['status']?.toString().toLowerCase();
    if (bookingId == null &&
        status != 'pending_payment' &&
        status != 'expired') {
      return null;
    }
    return CheckoutRecovery.fromRow(JsonMap.from(rows.first));
  }

  Future<List<JsonMap>> getOperatingSchedules() async {
    final rows = await _supabase
        .from('operating_schedules')
        .select('day_of_week, start_time, end_time, slot_minutes, is_active')
        .eq('is_active', true)
        .order('day_of_week')
        .order('start_time');
    return [for (final row in rows) JsonMap.from(row)];
  }

  Future<List<dynamic>> getFacilities() async {
    final response = await _supabase
        .from('facilities')
        .select()
        .eq('is_active', true);
    return response as List<dynamic>;
  }

  static String newCheckoutRequestId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Future<JsonMap> reserveCart(
    List<Booking> cart, {
    required String requestId,
  }) async {
    return _checkout(cart, requestId: requestId);
  }

  static const sandboxCheckoutHosts = {
    'checkout.sandbox.hit-pay.com',
    'securecheckout.sandbox.hit-pay.com',
  };

  static bool isSandboxCheckoutUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
      return false;
    }
    return sandboxCheckoutHosts.contains(uri.host);
  }

  /// HitPay sends `redirect_url` through the tab that opened checkout.
  /// Web keeps that tab. Mobile keeps the external browser.
  static bool get opensCheckoutInCurrentTab => kIsWeb;

  static String sandboxCheckoutWindowName({bool? web}) =>
      (web ?? kIsWeb) ? '_self' : '_blank';

  Future<Map<String, dynamic>> createHitpayPayment(String bookingId) {
    final origin = kIsWeb ? currentAppUri().origin : '';
    return _invokeHitpay(
      'create-hitpay-payment',
      bookingId,
      extra: origin.isEmpty ? const {} : {'returnOrigin': origin},
    );
  }

  Future<Map<String, dynamic>> getHitpayPaymentStatus(String bookingId) {
    return _invokeHitpay('hitpay-payment-status', bookingId);
  }

  Future<Map<String, dynamic>> _invokeHitpay(
    String functionName,
    String bookingId, {
    Map<String, String> extra = const {},
  }) async {
    if (_supabase.auth.currentSession == null) {
      throw const PaymentException('Sign in to pay.');
    }
    try {
      final response = await _supabase.functions.invoke(
        functionName,
        body: {'bookingId': bookingId, ...extra},
      );
      final data = response.data;
      if (data is! Map) {
        throw const PaymentException('Payment could not be started.');
      }
      return Map<String, dynamic>.from(data);
    } on FunctionException catch (error) {
      throw PaymentException(_functionMessage(error));
    }
  }

  String _functionMessage(FunctionException error) {
    final details = error.details;
    if (details is Map && details['error'] != null) {
      return details['error'].toString();
    }
    if (details is String && details.trim().isNotEmpty) return details.trim();
    return 'Payment could not be started.';
  }

  Future<JsonMap> demoPayCart(
    List<Booking> cart, {
    required String requestId,
    required String method,
  }) => _checkout(cart, requestId: requestId, demoMethod: method);

  Future<JsonMap> _checkout(
    List<Booking> cart, {
    required String requestId,
    String? demoMethod,
  }) async {
    if (_supabase.auth.currentUser == null) {
      throw StateError('Sign in to reserve a slot.');
    }
    final items = cart
        .map(
          (b) => {
            'facility_name': b.facilityName.toString(),
            'date': _date(b.date),
            'start_times': List<String>.from(b.timeSlots as List)
                .map(_databaseTime)
                .toList(),
          },
        )
        .toList();
    final result = await _supabase.rpc(
      demoMethod == null ? 'reserve_cart' : 'demo_pay_cart',
      params: {
        'p_request_id': requestId,
        if (demoMethod != null) 'p_method': demoMethod,
        'p_items': items,
        'p_expected_total': cart.fold<num>(
          0,
          (sum, b) => sum + (b.totalPrice as num),
        ),
      },
    );
    return JsonMap.from(result as Map);
  }

  Future<void> confirmPayment(String bookingId, num amount, String method) async {
    throw StateError(
      'Payment confirmation requires the verified server gateway.',
    );
  }

  static const _bookingItems =
      'booking_items(id, price, status, '
      'time_slots(slot_date, start_time, end_time, facilities(name)))';
  static const _hitpayPayments =
      'payments(status, payment_method, payment_gateway, paid_at, '
      'transaction_reference, billplz_id, hitpay_payment_request_id, '
      'hitpay_payment_method, currency, amount)';
  static const _legacyPayments =
      'payments(status, payment_method, payment_gateway, paid_at, '
      'transaction_reference, billplz_id, amount)';

  Future<List<Booking>> getUserBookings() async {
    final user = _supabase.auth.currentUser;
    if (user == null) return <Booking>[];
    try {
      final response = await _supabase
          .from('bookings')
          .select('*, $_bookingItems, $_hitpayPayments')
          .eq('user_id', user.id)
          .order('created_at', ascending: false);
      return _unpackBookings(response as List<dynamic>);
    } on PostgrestException catch (error) {
      if (!error.message.toLowerCase().contains('hitpay')) rethrow;
      final response = await _supabase
          .from('bookings')
          .select('*, $_bookingItems, $_legacyPayments')
          .eq('user_id', user.id)
          .order('created_at', ascending: false);
      return _unpackBookings(response as List<dynamic>);
    }
  }

  /// SCRUM-48: the signed-in student's own orders, newest first, each with
  /// all its sessions and payments. RLS also limits the rows to this user.
  Future<List<BookingOrder>> getMyOrders() async {
    final user = _supabase.auth.currentUser;
    if (user == null) throw StateError('Sign in to see your bookings.');
    final rows = await _loadMyOrderRows(user.id);
    // SCRUM-32: refunds are extra detail. If they cannot be read, the bookings
    // are still shown; the Refund status tab reports its own errors.
    var refundReadFailed = false;
    final refunds = <String, List<JsonMap>>{};
    try {
      final refundRows = await _readHistoryPages(
        user.id,
        (cursor) {
          var query = _supabase.from('refunds').select(
            '*, bookings!inner(user_id)',
          ).eq('bookings.user_id', user.id);
          if (cursor != null) query = query.gt('id', cursor);
          return query.order('id', ascending: true).limit(200);
        },
      );
      for (final r in refundRows) {
        refunds.putIfAbsent(r['booking_id'].toString(), () => []).add(r);
      }
    } catch (_) {
      // Keep the order visible, but distinguish unavailable from no refunds.
      refunds.clear();
      refundReadFailed = true;
    }
    if (_supabase.auth.currentUser?.id != user.id) {
      throw StateError('Account changed while loading booking history.');
    }
    return [
      for (final row in rows)
        BookingOrder.fromRow({
          ...JsonMap.from(row as Map),
          'refund_read_failed': refundReadFailed,
          'refunds': refunds[row['id'].toString()] ?? const [],
        }),
    ];
  }

  Future<List<JsonMap>> _readHistoryPages(
    String userId,
    Future<List<JsonMap>> Function(String? cursor) fetch,
  ) async {
    final rows = await readHistoryPages((cursor) async {
      if (_supabase.auth.currentUser?.id != userId) {
        throw StateError('Account changed while loading booking history.');
      }
      final page = await fetch(cursor);
      if (_supabase.auth.currentUser?.id != userId) {
        throw StateError('Account changed while loading booking history.');
      }
      return page;
    });
    rows.sort((a, b) {
      final dateA = DateTime.tryParse(a['created_at']?.toString() ?? '');
      final dateB = DateTime.tryParse(b['created_at']?.toString() ?? '');
      final byDate = (dateB ?? DateTime.utc(1970))
          .compareTo(dateA ?? DateTime.utc(1970));
      return byDate != 0 ? byDate : a['id'].toString().compareTo(b['id'].toString());
    });
    return rows;
  }

  Future<List<JsonMap>> _loadMyOrderRows(String userId) async {
    const bookingColumns =
        'id, booking_reference, status, total_amount, payment_deadline, '
        'created_at, is_demo, facility_name, booking_date, start_time, '
        '$_bookingItems, ';
    Future<List<JsonMap>> read(String payments) => _readHistoryPages(
      userId,
      (cursor) {
        var query = _supabase.from('bookings')
            .select('$bookingColumns$payments').eq('user_id', userId);
        if (cursor != null) query = query.gt('id', cursor);
        return query.order('id', ascending: true).limit(200);
      },
    );
    try {
      return await read(_hitpayPayments);
    } on PostgrestException catch (error) {
      if (!error.message.toLowerCase().contains('hitpay')) rethrow;
      return read(_legacyPayments);
    }
  }

  String _facilityMatchKey(String raw) {
    var s = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceFirstMapped(RegExp(r' 0+(\d+)$'), (m) => ' ${m[1]}');
    if (s == 'dart board' ||
        s == 'dart board 1' ||
        s == 'dart' ||
        s == 'board 1' ||
        s == 'dart 1') {
      return 'dart 1';
    }
    if (s == 'snooker table' ||
        s == 'snooker table 1' ||
        s == 'snooker' ||
        s == 'table 1' ||
        s == 'snooker 1') {
      return 'snooker 1';
    }
    return s;
  }

  String _formatTimeFlexible(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final ampmMatch = RegExp(
      r'^(\d{1,2}):(\d{2})(?::\d{2})?\s*(AM|PM)$',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (ampmMatch != null) {
      final hour = int.parse(ampmMatch[1]!);
      final min = ampmMatch[2]!;
      final period = ampmMatch[3]!.toUpperCase();
      return '$hour:$min $period';
    }
    final isoMatch = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(trimmed);
    if (isoMatch != null) {
      final hour = int.parse(isoMatch[1]!);
      final min = isoMatch[2]!;
      final h12 = hour % 12 == 0 ? 12 : hour % 12;
      final period = hour < 12 ? 'AM' : 'PM';
      return '$h12:$min $period';
    }
    return trimmed;
  }

  bool _isInactiveStatus(String stLower) {
    if (stLower.contains('closed') || stLower.contains('maintenance')) {
      return false;
    }
    return stLower.contains('cancel') ||
        stLower.contains('expir') ||
        stLower.contains('fail') ||
        stLower.contains('refund');
  }

  Future<List<Booking>> getBookingsForDate(DateTime date) async {
    final dateStr = _date(date);
    final bookings = <Booking>[];

    void addOrUpgrade(
      String facilityRaw,
      String timeRaw,
      String statusRaw, {
      bool forceUpgrade = false,
    }) {
      final fClean = facilityRaw.trim();
      final tClean = _formatTimeFlexible(timeRaw);
      final stClean = statusRaw.trim().toLowerCase();
      if (fClean.isEmpty || tClean.isEmpty) return;
      if (stClean == 'available' ||
          stClean == 'open' ||
          _isInactiveStatus(stClean)) {
        return;
      }

      final displayFac = _displayFacility(fClean);
      final matchFac = _facilityMatchKey(fClean);
      final idx = bookings.indexWhere(
        (b) =>
            _facilityMatchKey(b.facilityName) == matchFac &&
            b.timeSlots.contains(tClean),
      );

      final normalizedStatus =
          (stClean.contains('closed') || stClean.contains('maintenance'))
          ? 'closed'
          : (stClean == 'reserved' || stClean == 'pending_payment'
                ? 'reserved'
                : 'booked');

      if (idx == -1) {
        bookings.add(
          Booking(
            id: '$matchFac:$tClean',
            userId: '',
            facilityName: displayFac,
            date: date,
            timeSlots: [tClean],
            pricePerSession: 0,
            totalPrice: 0,
            status: normalizedStatus,
          ),
        );
      } else if (forceUpgrade &&
          bookings[idx].status != 'closed' &&
          normalizedStatus == 'closed') {
        bookings[idx] = Booking(
          id: bookings[idx].id,
          userId: bookings[idx].userId,
          facilityName: bookings[idx].facilityName,
          date: bookings[idx].date,
          timeSlots: bookings[idx].timeSlots,
          pricePerSession: bookings[idx].pricePerSession,
          totalPrice: bookings[idx].totalPrice,
          status: normalizedStatus,
        );
      }
    }

    // SCRUM-14: let a failure reach the calendar. Hiding it would return an
    // empty list, which looks the same as "every session is available".
    final response = await _supabase.rpc(
      'slot_availability',
      params: {'p_date': dateStr},
    );
    for (final r in (response as List)) {
      final map = JsonMap.from(r as Map);
      addOrUpgrade(
        (map['facility_name'] ?? '').toString(),
        (map['start_time'] ?? '').toString(),
        (map['status'] ?? '').toString(),
      );
    }

    try {
      final bookingRows = await _supabase
          .from('bookings')
          .select(
            'id, facility_name, booking_date, start_time, status, booking_items(id)',
          )
          .eq('booking_date', dateStr);
      for (final r in (bookingRows as List)) {
        final row = JsonMap.from(r as Map);
        addOrUpgrade(
          (row['facility_name'] ?? '').toString(),
          (row['start_time'] ?? '').toString(),
          (row['status'] ?? '').toString(),
          forceUpgrade: true,
        );
      }
    } catch (_) {}

    return bookings;
  }

  static String _date(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  static String _databaseTime(String value) {
    final match = RegExp(r'^(\d{1,2}):(\d{2}) (AM|PM)$')
        .firstMatch(value.trim());
    if (match == null) throw FormatException('Invalid start time', value);
    final hour = int.parse(match[1]!) % 12 + (match[3] == 'PM' ? 12 : 0);
    return '${hour.toString().padLeft(2, '0')}:${match[2]}:00';
  }

  static String _displayTime(String value) {
    final parts = value.split(':');
    final hour = int.parse(parts.first);
    return '${hour % 12 == 0 ? 12 : hour % 12}:${parts[1]} ${hour < 12 ? 'AM' : 'PM'}';
  }

  static String _displayFacility(String value) => value.replaceFirstMapped(
    RegExp(r' (\d+)$'),
    (m) => ' ${m[1]!.padLeft(2, '0')}',
  );

  Future<JsonMap> createReport({
    required String category,
    String? bookingId,
    String? subject,
    required String description,
    List<ReportPhotoUpload> photos = const [],
    String? requestId, // SCRUM-57: same id on retry = same report
  }) async {
    final user = _supabase.auth.currentUser;
    if (user == null) throw Exception('Must be logged in');
    final photoProblem = validateReportPhotos([for (final p in photos) p.bytes]);
    if (photoProblem != null) throw Exception(photoProblem);

    final cleanedSubject = (subject ?? '').trim();
    final fallbackTitle = description.split(RegExp(r'[.!?\n]')).first.trim();
    final finalSubject = cleanedSubject.isNotEmpty
        ? cleanedSubject
        : (fallbackTitle.isEmpty ? 'Facility report' : fallbackTitle);

    final ref =
        'REP-${DateTime.now().millisecondsSinceEpoch.toString().substring(5)}';

    String dbCategory = 'other';
    if (category == 'Booking Issue') dbCategory = 'booking_issue';
    if (category == 'Payment Issue') dbCategory = 'payment_issue';
    if (category == 'Facility Problem') dbCategory = 'facility_problem';
    if (category == 'Account Issue') dbCategory = 'account_issue';

    final row = {
      'report_reference': ref,
      'user_id': user.id,
      'related_booking_id': bookingId,
      'category': dbCategory,
      'is_refund_request': false,
      'subject': finalSubject,
      'description': description,
      'status': 'submitted',
      'client_request_id': ?requestId,
    };
    Future<JsonMap> save() => _supabase
        .from('reports')
        .insert(row)
        .select('id, report_reference')
        .single();

    JsonMap inserted;
    try {
      inserted = await _findReportByRequest(user.id, requestId) ?? await save();
    } catch (e) {
      // SCRUM-57: database/report_photos.sql not run yet. Send as before.
      if (!isMissingRequestIdColumn(e)) rethrow;
      row.remove('client_request_id');
      inserted = await save();
    }

    final reportId = inserted['id']?.toString();
    if (reportId != null && photos.isNotEmpty) {
      // SCRUM-57: a fixed path per photo, so a retry uploads only the
      // missing ones and never stores a photo twice.
      final done = await _savedReportPhotoPaths(reportId);
      var failed = 0;
      for (int i = 0; i < photos.length; i++) {
        final photo = photos[i];
        final mime = reportPhotoMime(photo.bytes)!;
        final storagePath = reportPhotoPath(user.id, reportId, i, mime);
        if (done.contains(storagePath)) continue;
        try {
          try {
            await _supabase.storage
                .from(reportBucket)
                .uploadBinary(
                  storagePath,
                  photo.bytes,
                  fileOptions: FileOptions(contentType: mime),
                );
          } on StorageException catch (e) {
            // Already uploaded by an earlier try.
            if (e.statusCode != '409' &&
                !e.message.toLowerCase().contains('exists')) {
              rethrow;
            }
          }
          await _supabase.from('report_attachments').insert({
            'report_id': reportId,
            'storage_path': storagePath,
            'file_name': photo.name,
            'mime_type': mime,
            'file_size_bytes': photo.bytes.length,
          });
        } catch (_) {
          failed++;
        }
      }
      if (failed > 0) {
        throw ReportPhotosIncomplete(
          reportId: reportId,
          reference: (inserted['report_reference'] ?? '').toString(),
          failed: failed,
          total: photos.length,
        );
      }
    }

    return JsonMap.from(inserted);
  }

  /// SCRUM-57: the report already saved for this draft, if any.
  Future<JsonMap?> _findReportByRequest(String userId, String? requestId) async {
    if (requestId == null) return null;
    final row = await _supabase
        .from('reports')
        .select('id, report_reference')
        .eq('user_id', userId)
        .eq('client_request_id', requestId)
        .maybeSingle();
    return row == null ? null : JsonMap.from(row);
  }

  Future<Set<String>> _savedReportPhotoPaths(String reportId) async {
    final rows = await _supabase
        .from('report_attachments')
        .select('storage_path')
        .eq('report_id', reportId);
    return {for (final r in rows) r['storage_path'].toString()};
  }

  /// SCRUM-57: saved photos of the student's reports, by report reference.
  Future<Map<String, List<JsonMap>>> getReportPhotos() async {
    final rows = await _supabase
        .from('report_attachments')
        .select('storage_path, file_name, reports!inner(report_reference)')
        .order('created_at');
    final result = <String, List<JsonMap>>{};
    for (final r in rows) {
      final ref = (r['reports'] as Map?)?['report_reference']?.toString();
      if (ref != null) result.putIfAbsent(ref, () => []).add(JsonMap.from(r));
    }
    return result;
  }

  /// SCRUM-57: a 10-minute private link to one saved report photo.
  Future<String> reportPhotoUrl(String storagePath) {
    final path = storagePath.trim();
    // Only files in our private bucket, never a web address from the database.
    if (path.isEmpty || path.contains('://')) {
      throw const FormatException('Not a report photo path');
    }
    return _supabase.storage.from(reportBucket).createSignedUrl(path, 600);
  }

  Future<List<dynamic>> getUserReports() async {
    final user = _supabase.auth.currentUser;
    if (user == null) return [];

    final response = await _supabase
        .from('reports')
        .select()
        .eq('user_id', user.id)
        .order('created_at', ascending: false);

    return response as List<dynamic>;
  }

  List<Booking> _unpackBookings(List<dynamic> response) {
    final results = <Booking>[];
    for (final row in response) {
      var status = row['status'].toString().toLowerCase();
      final deadline = DateTime.tryParse(
        row['payment_deadline']?.toString() ?? '',
      );
      if (status == 'pending_payment' &&
          deadline != null &&
          !deadline.isAfter(DateTime.now())) {
        status = 'expired';
      }
      final paid = (row['payments'] as List? ?? [])
          .cast<Map>()
          .where((p) => p['status'] == 'paid')
          .firstOrNull;
      final gateway = paid?['payment_gateway']?.toString();
      final method = paymentMethodName(
        paid?['hitpay_payment_method']?.toString(),
      );
      final label = switch (status) {
        'confirmed' => gateway == 'hitpay'
            ? 'Paid & Confirmed · SANDBOX${method == null ? '' : ' · $method'}'
            : row['is_demo'] == true
            ? 'Demo paid & confirmed'
            : 'Paid & Confirmed',
        'pending_payment' => 'Reserved - awaiting payment',
        'expired' => 'Expired - unpaid',
        _ => status,
      };
      final groups = <String, List>{};
      for (final raw in (row['booking_items'] as List? ?? [])) {
        final item = JsonMap.from(raw as Map);
        final slot = item['time_slots'] as Map?;
        if (slot == null) continue;
        final facility =
            (slot['facilities'] as Map?)?['name']?.toString() ??
            'Sports Facility';
        final key = '$facility|${slot['slot_date']}';
        groups.putIfAbsent(key, () => []).add(item);
      }
      for (final entry in groups.entries) {
        final first = entry.value.first['time_slots'] as Map;
        final times =
            entry.value
                .map((i) => (i['time_slots'] as Map)['start_time'].toString())
                .toList()
              ..sort();
        results.add(
          Booking(
            id: row['id'],
            reference: row['booking_reference'],
            paidAt: paid?['paid_at'],
            paymentRef:
                paid?['transaction_reference'] ??
                paid?['hitpay_payment_request_id'] ??
                paid?['billplz_id'],
            userId: row['user_id'],
            facilityName: _displayFacility(
              (first['facilities'] as Map)['name'].toString(),
            ),
            date: DateTime.parse(first['slot_date'].toString()),
            timeSlots: times.map(_displayTime).toList(),
            pricePerSession: entry.value.first['price'],
            totalPrice: entry.value.fold<num>(
              0,
              (sum, i) => sum + (i['price'] as num),
            ),
            status: label,
          ),
        );
      }
      if (groups.isEmpty) {
        final parts = row['admin_note']?.toString().split('|') ?? <String>[];
        results.add(
          Booking(
            id: row['id'],
            reference: row['booking_reference'],
            userId: row['user_id'],
            facilityName: parts.length >= 3
                ? parts[0]
                : 'Legacy booking - review required',
            date: parts.length >= 3
                ? DateTime.parse(parts[1])
                : DateTime.parse(row['created_at'].toString()),
            timeSlots: parts.length >= 3 ? parts[2].split(',') : <String>[],
            pricePerSession: 0,
            totalPrice: row['total_amount'],
            status: label,
          ),
        );
      }
    }
    return results;
  }
}