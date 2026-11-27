import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/models/tag.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:clipboard_manager/providers/settings_provider.dart';
import 'package:clipboard_manager/providers/view_provider.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:clipboard_manager/widgets/clipboard_grid_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

ClipboardItem _item(String id, {int minute = 0}) => ClipboardItem(
      id: id,
      text: 'text $id',
      createdAt: DateTime.utc(2026, 9, 17, 12, minute),
      updatedAt: DateTime.utc(2026, 9, 17, 12, minute),
    );

class _FakePb extends PocketBaseService {
  @override
  Future<void> initialize({String? url, String? dataDir}) async {}

  @override
  Future<List<Tag>> getTags() async => [];

  @override
  Future<dynamic> getAppSetting(String key) async => null;

  @override
  Future<Map<String, dynamic>> getAppSettings() async => {
        'history_limit': 500,
        'retention_days': 0,
        'ai_enabled': false,
      };

  @override
  Future<List<ClipboardItem>> getClipboardItems({
    int page = 1,
    int perPage = 200,
    String? filter,
    String? sort,
    String? search,
  }) async =>
      [];
}

class _FakeClipboard extends ClipboardService {
  _FakeClipboard(super.pb);

  @override
  void startMonitoring({Duration interval = const Duration(seconds: 1)}) {}

  @override
  Future<void> copyToClipboard(String content) async {}
}

Widget _wrap(List<ClipboardItem> items) {
  final pb = _FakePb();
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<SettingsProvider>(
        create: (_) => SettingsProvider(pb),
      ),
      ChangeNotifierProvider<ClipboardProvider>(
        create: (_) => ClipboardProvider(pb, _FakeClipboard(pb)),
      ),
      ChangeNotifierProvider<ViewProvider>(create: (_) => ViewProvider()),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: ClipboardGridView(
          items: items,
          onItemDetail: (_) {},
          onItemEdit: (_) {},
          onItemCopy: (_) {},
          onItemDelete: (_) {},
        ),
      ),
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('renders one card per item', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final items = List.generate(6, (i) => _item('card_$i', minute: i));

    await tester.pumpWidget(_wrap(items));
    await tester.pumpAndSettle();

    for (final item in items) {
      expect(
        find.byKey(ValueKey(item.id)),
        findsOneWidget,
        reason: '${item.id} should render exactly one card',
      );
    }
  });

  testWidgets('rebuilds cleanly when the list reorders after a copy',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final a = _item('a', minute: 0);
    final b = _item('b', minute: 1);
    final c = _item('c', minute: 2);

    await tester.pumpWidget(_wrap([a, b, c]));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Recopying `c` moves it to the top — the exact transition that used to
    // leave a blank slot where `c` was.
    final recopied = c.copyWith(
      copiedAt: ['2026-09-17T13:00:00.000Z'],
      updatedAt: DateTime.utc(2026, 9, 17, 13),
    );
    await tester.pumpWidget(_wrap([recopied, a, b]));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('a')), findsOneWidget);
    expect(find.byKey(const ValueKey('b')), findsOneWidget);
    expect(find.byKey(const ValueKey('c')), findsOneWidget);
  });

  testWidgets('drops only the removed card when an item is deleted',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final a = _item('a', minute: 0);
    final b = _item('b', minute: 1);
    final c = _item('c', minute: 2);

    await tester.pumpWidget(_wrap([a, b, c]));
    await tester.pumpAndSettle();

    await tester.pumpWidget(_wrap([a, c]));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('b')), findsNothing);
    expect(find.byKey(const ValueKey('a')), findsOneWidget);
    expect(find.byKey(const ValueKey('c')), findsOneWidget);
  });
}
