/// Stable keyset pagination for history tables with unique, ordered IDs.
Future<List<Map<String, dynamic>>> readHistoryPages(
  Future<List<Map<String, dynamic>>> Function(String? cursor) fetch,
) async {
  final result = <Map<String, dynamic>>[];
  String? cursor;
  final seen = <String>{};
  while (true) {
    final page = await fetch(cursor);
    if (page.isEmpty) return result;
    for (final row in page) {
      final id = row['id']?.toString();
      if (id == null || id.isEmpty || !seen.add(id)) {
        throw StateError('History page did not advance.');
      }
      result.add(row);
    }
    cursor = page.last['id'].toString();
  }
}
