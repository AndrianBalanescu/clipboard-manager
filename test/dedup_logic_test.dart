import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/utils/recent_content_ring.dart';

/// Unit test for the dedup logic used by PocketBaseService.deduplicateHistory().
/// We test the normalization + grouping logic in isolation — the service method
/// itself is a thin wrapper around this logic plus PocketBase batch-delete.
void main() {
  group('Dedup logic', () {
    test('identifies exact duplicates', () {
      final items = [
        {'id': 'a', 'text': 'hello world'},
        {'id': 'b', 'text': 'hello world'},
      ];
      final dupes = _findDupes(items);
      expect(dupes, ['b']);
    });

    test('keeps most recently updated copy (first in -updated sort)', () {
      // Items sorted by -updated, so first occurrence is the keeper.
      final items = [
        {'id': 'newest', 'text': 'same content'},
        {'id': 'older', 'text': 'same content'},
        {'id': 'oldest', 'text': 'same content'},
      ];
      final dupes = _findDupes(items);
      expect(dupes, ['older', 'oldest']);
    });

    test('normalizes whitespace before comparing', () {
      final items = [
        {'id': 'a', 'text': 'foo  bar\nbaz'},
        {'id': 'b', 'text': 'foo bar baz'},
      ];
      final dupes = _findDupes(items);
      expect(dupes, ['b']);
    });

    test('normalizes CRLF vs LF', () {
      final items = [
        {'id': 'a', 'text': 'line1\r\nline2'},
        {'id': 'b', 'text': 'line1\nline2'},
      ];
      final dupes = _findDupes(items);
      expect(dupes, ['b']);
    });

    test('does not flag different content as duplicates', () {
      final items = [
        {'id': 'a', 'text': 'hello'},
        {'id': 'b', 'text': 'world'},
      ];
      final dupes = _findDupes(items);
      expect(dupes, isEmpty);
    });

    test('skips empty text items', () {
      final items = [
        {'id': 'a', 'text': ''},
        {'id': 'b', 'text': ''},
      ];
      final dupes = _findDupes(items);
      expect(dupes, isEmpty);
    });

    test('skips whitespace-only text items', () {
      final items = [
        {'id': 'a', 'text': '   '},
        {'id': 'b', 'text': '  \n  '},
      ];
      final dupes = _findDupes(items);
      expect(dupes, isEmpty);
    });

    test('handles mixed dupes and unique items', () {
      final items = [
        {'id': '1', 'text': 'alpha'},
        {'id': '2', 'text': 'beta'},
        {'id': '3', 'text': 'alpha'},
        {'id': '4', 'text': 'gamma'},
        {'id': '5', 'text': 'beta'},
      ];
      final dupes = _findDupes(items);
      expect(dupes.toSet(), {'3', '5'});
    });

    test('returns empty for single item', () {
      final items = [
        {'id': 'a', 'text': 'only one'},
      ];
      final dupes = _findDupes(items);
      expect(dupes, isEmpty);
    });

    test('returns empty for empty list', () {
      final dupes = _findDupes([]);
      expect(dupes, isEmpty);
    });
  });
}

/// Mirrors the dedup logic in PocketBaseService.deduplicateHistory().
/// Returns the list of IDs that should be deleted (duplicates).
List<String> _findDupes(List<Map<String, String>> items) {
  if (items.length < 2) return [];

  final seen = <String, String>{};
  final dupes = <String>[];

  for (final item in items) {
    final text = item['text'] ?? '';
    if (text.isEmpty) continue;

    final norm = RecentContentRing.normalize(text);
    if (norm.isEmpty) continue;

    if (seen.containsKey(norm)) {
      dupes.add(item['id']!);
    } else {
      seen[norm] = item['id']!;
    }
  }

  return dupes;
}