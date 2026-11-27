import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/models/clipboard_item.dart';

class MockClipboardService extends ClipboardService {
  MockClipboardService(super.pb);

  @override
  void startMonitoring({Duration interval = const Duration(seconds: 1)}) {}

  @override
  Future<void> copyToClipboard(String content) async {}
}

ClipboardItem _item(String id, {String text = 'text'}) {
  final now = DateTime.now();
  return ClipboardItem(
    id: id,
    text: text,
    createdAt: now,
    updatedAt: now,
    tagIds: [],
  );
}

/// Mock that records deletes and updates without hitting a server.
class BatchMockPocketBase extends PocketBaseService {
  final List<String> deletedIds = [];
  final Map<String, Map<String, dynamic>> updates = {};

  @override
  Future<List<ClipboardItem>> getClipboardItems({
    int page = 1,
    int perPage = 200,
    String? filter,
    String? sort,
    String? search,
  }) async {
    // Return empty on reload — batchDelete calls loadItems on error recovery
    return [];
  }

  @override
  Future<void> deleteClipboardItem(String id) async {
    deletedIds.add(id);
  }

  @override
  Future<ClipboardItem> updateClipboardItem(
      String id, Map<String, dynamic> data) async {
    updates[id] = data;
    // Return a minimal item; provider doesn't use the return value in batchSetTag
    return _item(id);
  }
}

/// Mock that fails deletes to test error recovery.
class FailingDeleteMockPocketBase extends BatchMockPocketBase {
  @override
  Future<void> deleteClipboardItem(String id) async {
    throw Exception('Network error');
  }

  // The recovery reload reads these settings; without real values the real
  // implementation hits PocketBase (nothing listens in tests) and the retry
  // ladder swallows the batchDelete outcome, so the test would time out.
  @override
  Future<dynamic> getAppSetting(String key) async {
    if (key == 'history_limit') return 500;
    if (key == 'retention_days') return 0;
    return null;
  }

}

void main() {
  late BatchMockPocketBase mockPb;
  late MockClipboardService mockClipboard;
  late ClipboardProvider provider;

  setUp(() {
    mockPb = BatchMockPocketBase();
    mockClipboard = MockClipboardService(mockPb);
    provider = ClipboardProvider(mockPb, mockClipboard);
  });

  group('Selection mode', () {
    test('initial state is not in selection mode with empty selection', () {
      expect(provider.selectionMode, isFalse);
      expect(provider.selectedCount, 0);
      expect(provider.selectedIds, isEmpty);
      expect(provider.allSelected, isFalse);
    });

    test('toggleSelectionMode toggles mode and clears selection on exit', () {
      provider.toggleSelectionMode();
      expect(provider.selectionMode, isTrue);

      // Select an item
      provider.toggleItemSelection('1');
      expect(provider.selectedCount, 1);

      // Exiting selection mode clears selection
      provider.toggleSelectionMode();
      expect(provider.selectionMode, isFalse);
      expect(provider.selectedCount, 0);
    });
  });

  group('toggleItemSelection', () {
    test('adds and removes items from selection', () {
      provider.toggleSelectionMode();
      provider.toggleItemSelection('a');
      expect(provider.isSelected('a'), isTrue);
      expect(provider.selectedCount, 1);

      provider.toggleItemSelection('b');
      expect(provider.selectedCount, 2);

      // Toggle off
      provider.toggleItemSelection('a');
      expect(provider.isSelected('a'), isFalse);
      expect(provider.selectedCount, 1);
    });
  });

  group('toggleSelectAll', () {
    test('selects all items when not all selected', () {
      // Load items into provider
      provider.setItemsForTest([_item('1'), _item('2'), _item('3')]);

      provider.toggleSelectionMode();
      provider.toggleSelectAll();

      expect(provider.allSelected, isTrue);
      expect(provider.selectedCount, 3);
    });

    test('deselects all when all already selected', () {
      provider.setItemsForTest([_item('1'), _item('2')]);
      provider.toggleSelectionMode();
      provider.toggleSelectAll();
      expect(provider.allSelected, isTrue);

      provider.toggleSelectAll();
      expect(provider.selectedCount, 0);
      expect(provider.allSelected, isFalse);
    });

    test('allSelected is false when items list is empty', () {
      provider.toggleSelectionMode();
      provider.toggleSelectAll();
      expect(provider.allSelected, isFalse);
    });
  });

  group('batchDelete', () {
    test('no-op when no items selected', () async {
      await provider.batchDelete();
      expect(mockPb.deletedIds, isEmpty);
    });

    test('optimistically removes items and calls deleteClipboardItem per id',
        () async {
      provider.setItemsForTest([_item('1'), _item('2'), _item('3')]);
      provider.toggleSelectionMode();
      provider.toggleItemSelection('1');
      provider.toggleItemSelection('3');

      await provider.batchDelete();

      // Server deletes called for selected ids
      expect(mockPb.deletedIds, containsAll(['1', '3']));
      expect(mockPb.deletedIds.length, 2);

      // Selection cleared after batch delete
      expect(provider.selectionMode, isFalse);
      expect(provider.selectedCount, 0);
    });

    test('ignores 404 errors during delete', () async {
      // ponytail: 404 means already deleted — not an error worth surfacing
      final failPb = NotFoundMockPocketBase();
      final p = ClipboardProvider(failPb, MockClipboardService(failPb));
      p.setItemsForTest([_item('1')]);
      p.toggleSelectionMode();
      p.toggleItemSelection('1');

      await p.batchDelete();

      expect(p.error, isNull);
    });

    test('sets error and reloads on non-404 delete failures', () async {
      final failPb = FailingDeleteMockPocketBase();
      final p = ClipboardProvider(failPb, MockClipboardService(failPb));
      p.setItemsForTest([_item('1')]);
      p.toggleSelectionMode();
      p.toggleItemSelection('1');

      await p.batchDelete();

      expect(p.error, isNotNull);
    });
  });

  group('batchSetTag', () {
    test('no-op when no items selected', () async {
      await provider.batchSetTag('tag1', 'Work');
      expect(mockPb.updates, isEmpty);
    });

    test('optimistically updates tagIds and persists to server', () async {
      provider.setItemsForTest([_item('1'), _item('2')]);
      provider.toggleSelectionMode();
      provider.toggleItemSelection('1');
      provider.toggleItemSelection('2');

      await provider.batchSetTag('tag-9', 'Work');

      // Server updates called for both ids
      expect(mockPb.updates.keys, containsAll(['1', '2']));
      expect(mockPb.updates.length, 2);

      // Each update should contain the tag id in tags_relation
      for (final data in mockPb.updates.values) {
        expect(data['tags_relation'], contains('tag-9'));
      }

      // Selection cleared
      expect(provider.selectionMode, isFalse);
      expect(provider.selectedCount, 0);
    });

    test('does not duplicate tag if already present', () async {
      final item = _item('1', text: 'hello').copyWith(tagIds: ['tag-9']);
      provider.setItemsForTest([item]);
      provider.toggleSelectionMode();
      provider.toggleItemSelection('1');

      await provider.batchSetTag('tag-9', 'Work');

      // Update still called, but tag should not be duplicated
      final data = mockPb.updates['1']!;
      final tags = data['tags_relation'] as List;
      expect(tags.where((t) => t == 'tag-9').length, 1);
    });
  });

  group('togglePasteStackMode exits selection mode', () {
    test('entering paste-stack mode exits selection mode', () {
      provider.setItemsForTest([_item('1')]);
      provider.toggleSelectionMode();
      provider.toggleItemSelection('1');
      expect(provider.selectionMode, isTrue);

      provider.togglePasteStackMode();
      expect(provider.selectionMode, isFalse);
      expect(provider.pasteStackMode, isTrue);
    });
  });
}

/// Mock that throws 404 on delete — should be silently ignored.
class NotFoundMockPocketBase extends BatchMockPocketBase {
  @override
  Future<void> deleteClipboardItem(String id) async {
    throw Exception('404 Not Found');
  }
}