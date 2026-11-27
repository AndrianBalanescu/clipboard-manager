import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/services/statistics_service.dart';
import 'package:clipboard_manager/models/clipboard_item.dart';

void main() {
  ClipboardItem item({
    required String id,
    String text = 'hello',
    List<String> copiedAt = const [],
    List<String> tags = const [],
    Map<String, dynamic> ai = const {},
    DateTime? createdAt,
  }) {
    return ClipboardItem(
      id: id,
      text: text,
      createdAt: createdAt ?? DateTime(2025, 1, 15, 10),
      updatedAt: DateTime(2025, 1, 15, 10),
      copiedAt: copiedAt,
      tags: tags,
      ai: ai,
    );
  }

  group('StatisticsService', () {
    test('totalItems counts all items', () {
      final stats = StatisticsService(
        items: [item(id: '1'), item(id: '2'), item(id: '3')],
        tags: [],
      );
      expect(stats.totalItems, 3);
    });

    test('totalCopyEvents sums all copiedAt lengths', () {
      final stats = StatisticsService(
        items: [
          item(id: '1', copiedAt: ['2025-01-15T10:00:00', '2025-01-15T11:00:00']),
          item(id: '2', copiedAt: ['2025-01-15T12:00:00']),
          item(id: '3'),
        ],
        tags: [],
      );
      expect(stats.totalCopyEvents, 3);
    });

    test('favoritedCount counts items with Favorites tag', () {
      final stats = StatisticsService(
        items: [
          item(id: '1', tags: ['Favorites']),
          item(id: '2', tags: ['Favorites', 'work']),
          item(id: '3', tags: ['work']),
        ],
        tags: ['Favorites', 'work'],
      );
      expect(stats.favoritedCount, 2);
    });

    test('aiAnalyzedCount counts items with non-empty ai map', () {
      final stats = StatisticsService(
        items: [
          item(id: '1', ai: {'summary': 'test'}),
          item(id: '2', ai: {}),
          item(id: '3', ai: {'labels': ['a', 'b']}),
        ],
        tags: [],
      );
      expect(stats.aiAnalyzedCount, 2);
    });

    test('topCopiedItems returns top 5 by copy count, excludes zero-copy', () {
      final stats = StatisticsService(
        items: [
          item(id: '1', copiedAt: ['a', 'b', 'c']),
          item(id: '2', copiedAt: ['a']),
          item(id: '3'),
          item(id: '4', copiedAt: ['a', 'b']),
        ],
        tags: [],
      );
      final top = stats.topCopiedItems;
      expect(top.length, 3);
      expect(top[0].id, '1');
      expect(top[1].id, '4');
      expect(top[2].id, '2');
    });

    test('avgCopiesPerItem returns 0 for empty list', () {
      final stats = StatisticsService(items: [], tags: []);
      expect(stats.avgCopiesPerItem, 0);
    });

    test('avgCopiesPerItem computes average', () {
      final stats = StatisticsService(
        items: [
          item(id: '1', copiedAt: ['a', 'b']),
          item(id: '2', copiedAt: ['a']),
        ],
        tags: [],
      );
      expect(stats.avgCopiesPerItem, 1.5);
    });

    test('mostActiveHour returns hour with most items, -1 if empty', () {
      final stats = StatisticsService(items: [], tags: []);
      expect(stats.mostActiveHour, -1);

      final stats2 = StatisticsService(
        items: [
          item(id: '1', createdAt: DateTime(2025, 1, 15, 14)),
          item(id: '2', createdAt: DateTime(2025, 1, 15, 14)),
          item(id: '3', createdAt: DateTime(2025, 1, 15, 9)),
        ],
        tags: [],
      );
      expect(stats2.mostActiveHour, 14);
    });

    test('itemsPerDay buckets correctly for last 7 days', () {
      final now = DateTime.now();
      final stats = StatisticsService(
        items: [
          item(id: '1', createdAt: now),
          item(id: '2', createdAt: now.subtract(const Duration(days: 1))),
          item(id: '3', createdAt: now.subtract(const Duration(days: 3))),
        ],
        tags: [],
      );
      final daily = stats.itemsPerDay(days: 7);
      expect(daily.length, 7);
      expect(daily.last.count, 1); // today
      expect(daily[daily.length - 2].count, 1); // yesterday
      expect(daily[daily.length - 4].count, 1); // 3 days ago
    });
  });
}