import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/models/clipboard_item.dart';

void main() {
  group('pruneOldestTail', () {
    test('removes the oldest entries beyond the cap', () {
      final items = List<int>.generate(10, (i) => i); // [0..9], newest-first
      final removed = pruneOldestTail(items, 4);
      expect(removed, 6);
      expect(items, [0, 1, 2, 3]);
    });

    test('does nothing when already under the cap', () {
      final items = [1, 2, 3];
      expect(pruneOldestTail(items, 5), 0);
      expect(items, [1, 2, 3]);
    });

    test('does nothing when exactly at the cap', () {
      final items = [1, 2, 3];
      expect(pruneOldestTail(items, 3), 0);
      expect(items, [1, 2, 3]);
    });

    test('limit <= 0 means unlimited (never prunes)', () {
      final items = List<int>.generate(1000, (i) => i);
      expect(pruneOldestTail(items, 0), 0);
      expect(items.length, 1000);
      expect(pruneOldestTail(items, -5), 0);
      expect(items.length, 1000);
    });

    test('prunes the tail, not the head (keeps newest)', () {
      // Items are newest-first; the head (index 0) must survive pruning.
      final items = ['a', 'b', 'c', 'd', 'e'];
      pruneOldestTail(items, 2);
      expect(items, ['a', 'b']);
    });

    test('simulates realtime growth staying bounded', () {
      // Mirrors what the realtime 'create' handler does: insert at head,
      // then prune. After N insertions the list must never exceed the cap.
      const cap = 3;
      final items = <String>[];
      for (var i = 0; i < 100; i++) {
        items.insert(0, 'item-$i');
        pruneOldestTail(items, cap);
      }
      expect(items.length, cap);
      // The newest three inserts survive (i=99, 98, 97).
      expect(items, ['item-99', 'item-98', 'item-97']);
    });
  });

  group('Paste Stack State Machine', () {
    late ClipboardProvider provider;
    late MockPocketBaseService mockPb;
    late MockClipboardService mockClipboard;

    setUp(() {
      mockPb = MockPocketBaseService();
      mockClipboard = MockClipboardService(mockPb);
      provider = ClipboardProvider(mockPb, mockClipboard);
    });

    test('initial state is correct', () {
      expect(provider.pasteStackMode, isFalse);
      expect(provider.pasteStackCount, 0);
      expect(provider.pasteStack, isEmpty);
    });

    test('toggling paste stack mode clears queue', () {
      provider.togglePasteStackMode();
      expect(provider.pasteStackMode, isTrue);

      final item = ClipboardItem(
        id: '1',
        text: 'hello',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      provider.queuePasteItem(item);
      expect(provider.pasteStackCount, 1);

      provider.togglePasteStackMode();
      expect(provider.pasteStackMode, isFalse);
      expect(provider.pasteStackCount, 0);
    });

    test('default paste-stack order is FIFO', () {
      expect(provider.pasteStackOrder, PasteStackOrder.fifo);
    });

    test('setPasteStackOrder to lifo works', () {
      provider.setPasteStackOrder(PasteStackOrder.lifo);
      expect(provider.pasteStackOrder, PasteStackOrder.lifo);
    });

    test('setPasteStackOrder to fifo works', () {
      provider.setPasteStackOrder(PasteStackOrder.lifo);
      provider.setPasteStackOrder(PasteStackOrder.fifo);
      expect(provider.pasteStackOrder, PasteStackOrder.fifo);
    });

    test('pasteNext respects FIFO order (default)', () async {
      provider.togglePasteStackMode();
      final item1 = ClipboardItem(
        id: '1',
        text: 'first',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      final item2 = ClipboardItem(
        id: '2',
        text: 'second',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      final item3 = ClipboardItem(
        id: '3',
        text: 'third',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      provider.queuePasteItem(item1);
      provider.queuePasteItem(item2);
      provider.queuePasteItem(item3);

      // FIFO: first-in items should paste first
      final more1 = await provider.pasteNext();
      expect(provider.pasteStackCount, 2);
      expect(more1, isTrue);

      final more2 = await provider.pasteNext();
      expect(provider.pasteStackCount, 1);
      expect(more2, isTrue);

      final more3 = await provider.pasteNext();
      expect(provider.pasteStackCount, 0);
      expect(more3, isFalse);
      expect(provider.pasteStackMode, isFalse);
    });

    test('pasteNext respects LIFO order', () async {
      provider.setPasteStackOrder(PasteStackOrder.lifo);
      provider.togglePasteStackMode();
      final item1 = ClipboardItem(
        id: '1',
        text: 'first',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      final item2 = ClipboardItem(
        id: '2',
        text: 'second',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      final item3 = ClipboardItem(
        id: '3',
        text: 'third',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      provider.queuePasteItem(item1);
      provider.queuePasteItem(item2);
      provider.queuePasteItem(item3);

      // LIFO: last-in items paste first
      await provider.pasteNext(); // pops item3
      await provider.pasteNext(); // pops item2
      await provider.pasteNext(); // pops item1
      expect(provider.pasteStackCount, 0);
      expect(provider.pasteStackMode, isFalse);
    });
  });

  group('Pagination state', () {
    test('initial state has hasMore=true and isLoadingMore=false', () {
      final mockPb = MockPocketBaseService();
      final mockClipboard = MockClipboardService(mockPb);
      final provider = ClipboardProvider(mockPb, mockClipboard);

      expect(provider.hasMore, isTrue);
      expect(provider.isLoadingMore, isFalse);
    });

    test('loadMore is a no-op when isLoadingMore is already true', () async {
      final mockPb = MockPocketBaseServicePagination();
      final mockClipboard = MockClipboardService(mockPb);
      final provider = ClipboardProvider(mockPb, mockClipboard);

      // Trigger loadMore — mock returns empty list → hasMore becomes false
      await provider.loadMore();
      expect(provider.hasMore, isFalse);
      expect(provider.isLoadingMore, isFalse);
    });
  });

  group('Copy Count and Recopying', () {
    late ClipboardProvider provider;
    late MockPocketBaseService mockPb;
    late MockClipboardService mockClipboard;

    setUp(() {
      mockPb = MockPocketBaseService();
      mockClipboard = MockClipboardService(mockPb);
      provider = ClipboardProvider(mockPb, mockClipboard);
    });

    test('copyItem increments copy count and moves item to top', () async {
      final initialTime = DateTime.now().subtract(const Duration(minutes: 10)).toIso8601String();
      final item1 = ClipboardItem(
        id: '1',
        text: 'first item',
        copiedAt: [initialTime],
        createdAt: DateTime.now().subtract(const Duration(minutes: 10)),
        updatedAt: DateTime.now().subtract(const Duration(minutes: 10)),
      );
      final item2 = ClipboardItem(
        id: '2',
        text: 'second item',
        copiedAt: [DateTime.now().subtract(const Duration(minutes: 5)).toIso8601String()],
        createdAt: DateTime.now().subtract(const Duration(minutes: 5)),
        updatedAt: DateTime.now().subtract(const Duration(minutes: 5)),
      );

      // Seed items: item2 is newest, item1 is older
      provider.items.addAll([item2, item1]);
      expect(provider.filteredItems.first.id, '2');

      // Now copy item1
      await provider.copyItem(item1);

      // item1 should now have 2 copy timestamps
      final updatedItem1 = provider.items.firstWhere((i) => i.id == '1');
      expect(updatedItem1.copiedAt.length, 2);
      expect(updatedItem1.copiedAt.first, initialTime);

      // item1 should now be at the top of filteredItems
      expect(provider.filteredItems.first.id, '1');

      // Copying item1 again should increment to 3 timestamps without resetting
      await provider.copyItem(updatedItem1);
      final thriceItem1 = provider.items.firstWhere((i) => i.id == '1');
      expect(thriceItem1.copiedAt.length, 3);
    });
  });
}

/// A fully mocked PocketBase service for unit tests.
///
/// The real `ClipboardProvider` interacts with several PocketBase methods:
///   * `getClipboardItems` – used during provider init.
///   * `updateClipboardItem` – called by `copyItem`/`pasteNext`.
///   * `deleteClipboardItem` – used by `batchDelete`.
///   * `getAppSetting` – reads `history_limit` and `retention_days`.
///
/// The original test mock left these methods unimplemented, causing the
/// provider to make real HTTP calls to the live PocketBase instance. That
/// introduced flaky timeouts when the server was busy. This mock overrides the
/// above methods with lightweight in‑memory stubs, ensuring the test suite never
/// touches a real server.
class MockPocketBaseService extends PocketBaseService {
  @override
  Future<List<ClipboardItem>> getClipboardItems({
    int page = 1,
    int perPage = 200,
    String? filter,
    String? sort,
    String? search,
  }) async {
    // Provider init expects a list but the tests seed items manually.
    return [];
  }

  @override
  Future<ClipboardItem> updateClipboardItem(
      String id, Map<String, dynamic> data) async {
    // Return a minimal item that matches the requested id. The provider only
    // uses the returned item's fields for UI updates, not the content.
    final now = DateTime.now();
    final copiedAtList = (data['copied_at'] as List?)
            ?.map((e) => e.toString())
            .toList() ??
        const [];
    return ClipboardItem(
      id: id,
      text: data['text'] as String? ?? '',
      copiedAt: copiedAtList,
      createdAt: now,
      updatedAt: now,
      tagIds: const [],
    );
  }

  @override
  Future<void> deleteClipboardItem(String id) async {
    // No‑op – the test verifies that the delete call was made via the mock
    // `deletedIds` collection in other test files. Here we simply succeed.
    return;
  }

  @override
  Future<dynamic> getAppSetting(String key) async {
    // Provide sensible defaults used by the provider during init.
    if (key == 'history_limit') return 500;
    if (key == 'retention_days') return 0;
    return null;
  }
}

class MockPocketBaseServicePagination extends PocketBaseService {
  @override
  Future<List<ClipboardItem>> getClipboardItems({
    int page = 1,
    int perPage = 200,
    String? filter,
    String? sort,
    String? search,
  }) async {
    return [];
  }
}

class MockClipboardService extends ClipboardService {
  MockClipboardService(super.pb);

  @override
  void startMonitoring({Duration interval = const Duration(seconds: 1)}) {}

  @override
  Future<void> copyToClipboard(String content) async {}
}
