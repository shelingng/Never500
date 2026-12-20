import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/services/push_registration_queue.dart';

void main() {
  test('logout invalidates stale work and waits for in-flight registration', () async {
    final queue = PushRegistrationQueue();
    final inFlight = Completer<void>();
    final started = Completer<void>();
    final events = <String>[];
    final generation = queue.generation;
    final register = queue.run(() async {
      events.add('register');
      started.complete();
      await inFlight.future;
      events.add('registered');
    });
    await started.future;
    final stale = queue.run(() async {
      if (queue.isCurrent(generation)) events.add('stale refresh');
    });
    queue.invalidate();
    final logout = queue.run(() async { events.add('cleanup'); });
    expect(events, ['register']);
    inFlight.complete();
    await Future.wait([register, stale, logout]);
    expect(events, ['register', 'registered', 'cleanup']);
  });

  test('registration failure does not block logout', () async {
    final queue = PushRegistrationQueue();
    final failed = queue.run(() async { throw StateError('offline'); });
    await expectLater(failed, throwsStateError);
    var cleaned = false;
    await queue.run(() async { cleaned = true; });
    expect(cleaned, isTrue);
  });
}
