import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/services/history_pages.dart';

void main() {
  test('reads past a short page until the server returns empty', () async {
    final cursors = <String?>[];
    final rows = await readHistoryPages((cursor) async {
      cursors.add(cursor);
      if (cursor == null) return [{'id': 'a'}, {'id': 'b'}];
      if (cursor == 'b') return [{'id': 'c'}];
      return [];
    });
    expect(cursors, [null, 'b', 'c']);
    expect(rows.map((r) => r['id']), ['a', 'b', 'c']);
  });

  test('fails rather than hanging or silently dropping repeated pages', () async {
    await expectLater(readHistoryPages((_) async => [{'id': 'a'}]),
        throwsStateError);
  });
}
