// SCRUM-65: report photo thumbnails work with the keyboard and show focus.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/widgets/photo_thumb_button.dart';

void main() {
  testWidgets('Tab shows a ring on the photo and Enter opens it', (
    tester,
  ) async {
    final opened = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              for (var i = 0; i < 2; i++)
                PhotoThumbButton(
                  onTap: () => opened.add(i),
                  child: const SizedBox(width: 96, height: 72),
                ),
            ],
          ),
        ),
      ),
    );
    BoxDecoration? ring(int i) =>
        tester
                .widget<Container>(
                  find
                      .descendant(
                        of: find.byType(PhotoThumbButton).at(i),
                        matching: find.byType(Container),
                      )
                      .first,
                )
                .foregroundDecoration
            as BoxDecoration?;

    expect(ring(0), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(ring(0), isNotNull, reason: 'first photo shows the focus ring');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opened, [0]);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(ring(0), isNull);
    expect(ring(1), isNotNull, reason: 'Tab moves to the second photo');
  });
}
