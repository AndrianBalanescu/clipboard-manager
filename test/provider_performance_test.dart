import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePb extends PocketBaseService {
  @override
  Future<void> initialize({String? url, String? dataDir}) async {}

  @override
  Future<List<ClipboardItem>> getClipboardItems({
    int page = 1,
    int perPage = 200,
    String? filter,
    String? sort,
    String? search,
  }) async =>
      [];

  @override
  Future<dynamic> getAppSetting(String key) async => null;
}

class _FakeClipboard extends ClipboardService {
  _FakeClipboard(super.pb);
  @override
  void startMonitoring({Duration interval = const Duration(seconds: 1)}) {}
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('ClipboardProvider memoization', () {
    test('memoizes filteredItems across multiple reads without mutations', () {
      final pb = _FakePb();
      final cp = ClipboardProvider(pb, _FakeClipboard(pb));

      final item1 = ClipboardItem(
        id: '1',
        text: 'Item 1',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      final item2 = ClipboardItem(
        id: '2',
        text: 'Item 2',
        createdAt: DateTime.now().add(const Duration(seconds: 1)),
        updatedAt: DateTime.now().add(const Duration(seconds: 1)),
      );

      cp.setItemsForTest([item1, item2]);

      final firstRead = cp.filteredItems;
      final secondRead = cp.filteredItems;
      final count = cp.filteredCount;

      // Identity check: exact same list instance is returned (memoized)
      expect(identical(firstRead, secondRead), isTrue);
      expect(count, 2);

      // Mutating filter invalidates cache
      cp.setFilterFavorites(true);
      final favoritedRead = cp.filteredItems;
      expect(identical(firstRead, favoritedRead), isFalse);
      expect(favoritedRead.isEmpty, isTrue);
    });
  });
}
