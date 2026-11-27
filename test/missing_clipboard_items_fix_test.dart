import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/utils/recent_content_ring.dart';

void main() {
  group('Missing Clipboard Items Fix Tests', () {
    test('ClipboardItem preserves exact multiline text formatting and indentation', () {
      const multilineSnippet = '''
function test() {
  const a = 1;
  return a + 2;
}''';
      final item = ClipboardItem(
        id: 'rec_1',
        text: multilineSnippet,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      expect(item.displayContent, multilineSnippet);
      expect(item.displayContent.contains('\n'), isTrue);
      expect(item.displayContent.contains('  const a = 1;'), isTrue);
    });

    test('Single-character clipboard items are valid and not empty', () {
      for (final char in ['a', '1', '🚀', '#', '{', ' ']) {
        final item = ClipboardItem(
          id: 'rec_single',
          text: char,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
        if (char.trim().isEmpty) {
          expect(item.text, ' ');
        } else {
          expect(item.displayContent, char);
          expect(item.displayContent.isNotEmpty, isTrue);
        }
      }
    });

    test('effectiveDate prioritizes latest recopy event over updatedAt/createdAt', () {
      final t1 = DateTime.parse('2026-09-15T10:00:00.000Z');
      final t2 = DateTime.parse('2026-09-15T11:00:00.000Z');
      final t3 = DateTime.parse('2026-09-15T12:00:00.000Z');

      final item = ClipboardItem(
        id: 'rec_bump',
        text: 'hello world',
        createdAt: t1,
        updatedAt: t2,
        copiedAt: [
          '2026-09-15T10:00:00.000Z',
          '2026-09-15T12:00:00.000Z',
        ],
      );

      expect(item.latestCopiedAt, t3.toLocal());
      expect(item.effectiveDate, t3.toLocal());
    });

    test('RecentContentRing deduplication works for normalizations', () {
      final ring = RecentContentRing(5);
      ring.markSeen('hello  world');
      expect(ring.contains('hello world'), isTrue);
      expect(ring.contains('hello\nworld'), isTrue);
    });
  });
}
