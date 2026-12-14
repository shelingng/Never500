// SCRUM-14: the calendar must tell "everything is free" apart from
// "availability could not be loaded".
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:krp_play/services/booking_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

BookingService serviceWith(MockClientHandler handler) {
  final client = SupabaseClient(
    'https://example.supabase.co',
    'test-publishable-key',
    httpClient: MockClient(handler),
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
  addTearDown(client.dispose);
  return BookingService(client: client);
}

http.Response json(http.Request request, Object body, [int status = 200]) =>
    http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
      request: request,
    );

bool isAvailability(http.Request r) => r.url.path.endsWith('slot_availability');

void main() {
  final date = DateTime(2026, 12, 18);

  test('a lost connection is an error, not a free calendar', () async {
    final service = serviceWith(
      (request) async => throw http.ClientException('offline'),
    );
    await expectLater(
      service.getBookingsForDate(date),
      throwsA(isA<http.ClientException>()),
    );
  });

  test('a server failure is an error, not a free calendar', () async {
    final service = serviceWith(
      (request) async => isAvailability(request)
          ? json(request, {'message': 'denied', 'code': '42501'}, 403)
          : json(request, []),
    );
    await expectLater(
      service.getBookingsForDate(date),
      throwsA(isA<PostgrestException>()),
    );
  });

  test('held, booked, closed and past sessions are all blocked', () async {
    final statuses = ['reserved', 'booked', 'closed', 'past', 'available'];
    final service = serviceWith(
      (request) async => json(
        request,
        isAvailability(request)
            ? [
                for (var i = 0; i < statuses.length; i++)
                  {
                    'facility_name': 'Badminton Court 1',
                    'slot_date': '2026-12-18',
                    'start_time': '${17 + i}:00:00',
                    'status': statuses[i],
                  },
              ]
            : [],
      ),
    );
    final result = await service.getBookingsForDate(date);
    expect(
      {for (final b in result) b.timeSlots.single: b.status},
      {
        '5:00 PM': 'reserved',
        '6:00 PM': 'booked',
        '7:00 PM': 'closed',
        '8:00 PM': 'booked',
      },
    );
  });
}
