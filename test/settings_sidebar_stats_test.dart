import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:clipboard_manager/providers/settings_provider.dart';
import 'package:clipboard_manager/providers/view_provider.dart';
import 'package:clipboard_manager/screens/settings_window_content.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:clipboard_manager/services/shortcut_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePb extends PocketBaseService {
  Map<String, int> sidebarStats = const {
    'total': 3,
    'copies': 5,
    'favorites': 1,
    'aiAnalyzed': 2,
  };

  @override
  Future<Map<String, int>> getSidebarStats({String? favoritesTagId}) async =>
      sidebarStats;

  @override
  Future<void> initialize({String? url, String? dataDir}) async {}

  @override
  Future<dynamic> getAppSetting(String key) async {
    if (key == 'history_limit') return 500;
    if (key == 'retention_days') return 0;
    return null;
  }

  @override
  Future<Map<String, dynamic>> getAppSettings() async => {
        'ai_enabled': false,
        'ai_provider': 'custom',
        'history_limit': 500,
        'retention_days': 0,
      };
}

class _FakeClipboard extends ClipboardService {
  _FakeClipboard(super.pb);

  @override
  void startMonitoring({Duration interval = const Duration(seconds: 1)}) {}

  @override
  Future<void> copyToClipboard(String content) async {}
}

ClipboardItem _item({
  required String id,
  List<String> copiedAt = const [],
  List<String> tags = const [],
  Map<String, dynamic> ai = const {},
}) {
  final now = DateTime.now();
  return ClipboardItem(
    id: id,
    text: 'clip $id',
    tags: tags,
    ai: ai,
    copiedAt: copiedAt,
    createdAt: now,
    updatedAt: now,
  );
}

/// Reads the counter shown beside [label] inside the sidebar statistics block.
///
/// Scoped to the row containing the label so it cannot match unrelated numbers
/// elsewhere in Settings (for example the grid column count).
int _sidebarStatValue(WidgetTester tester, String label) {
  final labelFinder = find.text(label);
  expect(labelFinder, findsOneWidget, reason: 'expected a $label stat row');
  final rowFinder = find.ancestor(of: labelFinder, matching: find.byType(Row));
  final texts = find
      .descendant(of: rowFinder.first, matching: find.byType(Text))
      .evaluate()
      .map((element) => (element.widget as Text).data)
      .whereType<String>()
      .toList();
  // Row layout is [label, value]; the value is the last text.
  return int.parse(texts.last);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// The numbers the sidebar must show for the seeded history.
  const expectedItems = 3;
  const expectedCopies = 5;
  const expectedFavorites = 1;
  const expectedAi = 2;

  Future<void> pumpSettings(
    WidgetTester tester,
    ClipboardProvider provider, {
    Map<String, int>? serverStats,
  }) async {
    final pb = provider.pocketBaseService as _FakePb;
    if (serverStats != null) pb.sidebarStats = serverStats;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<PocketBaseService>.value(value: pb),
          ChangeNotifierProvider<SettingsProvider>(
            create: (_) => SettingsProvider(pb),
          ),
          ChangeNotifierProvider<ClipboardProvider>.value(value: provider),
          ChangeNotifierProvider<ViewProvider>(create: (_) => ViewProvider()),
          ChangeNotifierProvider<ShortcutService>(
            create: (_) => ShortcutService(),
          ),
        ],
        child: const MaterialApp(home: SettingsWindowContent()),
      ),
    );
    await tester.pumpAndSettle();
  }

  ClipboardProvider seededProvider() {
    final pb = _FakePb();
    final provider = ClipboardProvider(pb, _FakeClipboard(pb));
    provider.setItemsForTest([
      _item(
        id: 'a',
        tags: const ['Favorites'],
        ai: const {'summary': 'x'},
        copiedAt: const ['2026-09-17T10:00:00Z'],
      ),
      _item(
        id: 'b',
        ai: const {'summary': 'y'},
        copiedAt: const [
          '2026-09-17T10:00:00Z',
          '2026-09-17T11:00:00Z',
        ],
      ),
      _item(
        id: 'c',
        copiedAt: const [
          '2026-09-17T10:00:00Z',
          '2026-09-17T11:00:00Z',
        ],
      ),
    ]);
    return provider;
  }

  testWidgets('sidebar shows live clipboard statistics', (tester) async {
    final provider = seededProvider();
    await pumpSettings(tester, provider);

    expect(find.text('STATISTICS'), findsOneWidget);
    expect(_sidebarStatValue(tester, 'Items'), expectedItems);
    expect(_sidebarStatValue(tester, 'Copies'), expectedCopies);
    expect(_sidebarStatValue(tester, 'Favorites'), expectedFavorites);
    expect(_sidebarStatValue(tester, 'AI analyzed'), expectedAi);
  });

  testWidgets('sidebar statistics stay visible on every pane', (tester) async {
    final provider = seededProvider();
    await pumpSettings(tester, provider);

    for (final pane in ['General', 'AI', 'History & Data', 'Shortcuts']) {
      await tester.tap(find.text(pane));
      await tester.pumpAndSettle();

      expect(
        find.text('STATISTICS'),
        findsOneWidget,
        reason: 'sidebar stats should remain on the $pane pane',
      );
      expect(_sidebarStatValue(tester, 'Items'), expectedItems);
      expect(_sidebarStatValue(tester, 'Copies'), expectedCopies);
    }
  });

  testWidgets('sidebar statistics come from the full database, not loaded pages',
      (tester) async {
    // Seed a single item locally but tell the server there are 612 — the
    // sidebar must show the database total, not the loaded page count.
    final provider = seededProvider();
    provider.setItemsForTest(provider.items.take(1).toList());
    await pumpSettings(tester, provider, serverStats: const {
      'total': 612,
      'copies': 1400,
      'favorites': 12,
      'aiAnalyzed': 590,
    });

    expect(_sidebarStatValue(tester, 'Items'), 612);
    expect(_sidebarStatValue(tester, 'Copies'), 1400);
    expect(_sidebarStatValue(tester, 'Favorites'), 12);
    expect(_sidebarStatValue(tester, 'AI analyzed'), 590);
  });

  testWidgets('sidebar statistics explain the database-wide scope', (tester) async {
    final provider = seededProvider();
    await pumpSettings(tester, provider);

    final tooltip = tester.widget<Tooltip>(
      find
          .ancestor(
            of: find.text('STATISTICS'),
            matching: find.byType(Tooltip),
          )
          .first,
    );
    expect(tooltip.message, contains('entire PocketBase clipboard collection'));
  });
}
