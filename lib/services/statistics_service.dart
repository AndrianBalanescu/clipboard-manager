import '../models/clipboard_item.dart';
import '../utils/content_type_detector.dart';

/// Aggregate clipboard usage statistics computed from in-memory items.
///
/// All computations are O(n) over the current item list — no PocketBase
/// queries, no async. The provider already filters/paginates items before
/// they reach us, so n is bounded by `_historyLimit` (default 500).
class StatisticsService {
  final List<ClipboardItem> items;
  final List<String> tags;

  StatisticsService({required this.items, required this.tags});

  int get totalItems => items.length;

  int get totalCopyEvents =>
      items.fold(0, (sum, item) => sum + item.copiedAt.length);

  int get favoritedCount =>
      items.where((i) => i.tags.contains('Favorites')).length;

  int get aiAnalyzedCount =>
      items.where((i) => i.ai.isNotEmpty).length;

  /// Items per content type, derived from the text field.
  Map<ContentType, int> get contentTypeBreakdown {
    final counts = <ContentType, int>{
      ContentType.plain: 0,
      ContentType.url: 0,
      ContentType.code: 0,
      ContentType.json: 0,
      ContentType.email: 0,
      ContentType.filePath: 0,
    };
    for (final item in items) {
      final text = item.displayContent;
      if (text.isNotEmpty) {
        final type = ContentTypeDetector.detect(text);
        counts[type] = (counts[type] ?? 0) + 1;
      } else if (item.file != null) {
        // Images don't have text — count as a separate bucket via 'plain'
        // since ContentType enum doesn't have an image type.
        counts[ContentType.plain] = (counts[ContentType.plain] ?? 0) + 1;
      }
    }
    return counts;
  }

  /// Items created per day for the last [days] days (oldest first).
  /// Returns a list of (date, count) pairs.
  List<DailyCount> itemsPerDay({int days = 7}) {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day)
        .subtract(Duration(days: days - 1));
    final buckets = List.generate(days, (i) {
      return DailyCount(date: start.add(Duration(days: i)), count: 0);
    });

    for (final item in items) {
      final day = DateTime(
          item.createdAt.year, item.createdAt.month, item.createdAt.day);
      final idx = day.difference(start).inDays;
      if (idx >= 0 && idx < days) {
        buckets[idx].count++;
      }
    }
    return buckets;
  }

  /// Top 5 most-copied items (by copiedAt length).
  List<ClipboardItem> get topCopiedItems {
    final sorted = List<ClipboardItem>.from(items)
      ..sort((a, b) => b.copiedAt.length.compareTo(a.copiedAt.length));
    return sorted.take(5).where((i) => i.copiedAt.isNotEmpty).toList();
  }

  /// Average copies per item.
  double get avgCopiesPerItem =>
      items.isEmpty ? 0 : totalCopyEvents / items.length;

  /// Most active hour of the day (0-23), or -1 if no data.
  int get mostActiveHour {
    final hourCounts = List.filled(24, 0);
    for (final item in items) {
      hourCounts[item.createdAt.hour]++;
    }
    int maxHour = -1;
    int maxCount = 0;
    for (int h = 0; h < 24; h++) {
      if (hourCounts[h] > maxCount) {
        maxCount = hourCounts[h];
        maxHour = h;
      }
    }
    return maxCount > 0 ? maxHour : -1;
  }

  /// Total size of all text content in bytes (approximate).
  int get totalTextSizeBytes =>
      items.fold(0, (sum, item) => sum + item.displayContent.length);
}

/// A single day's item count for charting.
class DailyCount {
  final DateTime date;
  int count;

  DailyCount({required this.date, this.count = 0});
}