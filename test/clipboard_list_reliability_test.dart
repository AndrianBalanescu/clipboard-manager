import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:flutter_test/flutter_test.dart';

ClipboardItem _item({
  required String id,
  required DateTime updatedAt,
  List<String> copiedAt = const [],
  String? text,
}) =>
    ClipboardItem(
      id: id,
      text: text ?? id,
      copiedAt: copiedAt,
      createdAt: updatedAt.subtract(const Duration(minutes: 1)),
      updatedAt: updatedAt,
    );

void main() {
  group('clipboard list reliability', () {
    test('pagination plus realtime overlap keeps one card per record id', () {
      final newest = _item(
        id: 'newest',
        updatedAt: DateTime.utc(2026, 9, 17, 12),
      );
      final existing = _item(
        id: 'existing',
        updatedAt: DateTime.utc(2026, 9, 17, 11),
      );
      final older = _item(
        id: 'older',
        updatedAt: DateTime.utc(2026, 9, 17, 10),
      );

      // Realtime inserts `newest` before a concurrently requested page returns
      // the same record. The visible list must not receive duplicate keys/cards.
      final reconciled = uniqueItemsById([newest, existing, newest, older]);

      expect(
          reconciled.map((item) => item.id), ['newest', 'existing', 'older']);
    });

    test('the first instance wins when a response overlaps a realtime item',
        () {
      final freshRealtimeVersion = _item(
        id: 'same',
        text: 'fresh realtime version',
        updatedAt: DateTime.utc(2026, 9, 17, 12),
      );
      final stalePageVersion = _item(
        id: 'same',
        text: 'stale page version',
        updatedAt: DateTime.utc(2026, 9, 17, 10),
      );

      final reconciled =
          uniqueItemsById([freshRealtimeVersion, stalePageVersion]);

      expect(reconciled, hasLength(1));
      expect(reconciled.single.displayContent, 'fresh realtime version');
    });

    test('recopy timestamp makes a card sort ahead of newer creation time', () {
      final recopiedOldItem = _item(
        id: 'recopied',
        updatedAt: DateTime.utc(2026, 9, 17, 8),
        copiedAt: ['2026-09-17T13:00:00.000Z'],
      );
      final newerCreatedItem = _item(
        id: 'new',
        updatedAt: DateTime.utc(2026, 9, 17, 12),
      );

      final items = [newerCreatedItem, recopiedOldItem]
        ..sort((a, b) => b.effectiveDate.compareTo(a.effectiveDate));

      expect(items.map((item) => item.id), ['recopied', 'new']);
    });
  });
}
