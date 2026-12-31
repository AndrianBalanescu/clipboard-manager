import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/services/diagnostics_service.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:clipboard_manager/widgets/diagnostics_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _FakePb extends PocketBaseService {
  @override
  Future<void> initialize({String? url, String? dataDir}) async {}

  @override
  Future<Map<String, int>> getSidebarStats({
    String? favoritesTagId,
  }) async =>
      {
        'total': 1001,
        'copies': 2345,
        'favorites': 12,
        'aiAnalyzed': 900,
      };

  @override
  Future<Map<String, dynamic>> getAppSettings() async => {
        'ai_enabled': false,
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

/// Reads the numeric value shown in the same card as [label]
/// (nearest Column ancestor: [label, value]).
int _cardValue(WidgetTester tester, String label) {
  final labelFinder = find.text(label);
  expect(labelFinder, findsOneWidget, reason: 'expected a "$label" card');
  final columnFinder =
      find.ancestor(of: labelFinder, matching: find.byType(Column)).first;
  final texts = find
      .descendant(of: columnFinder, matching: find.byType(Text))
      .evaluate()
      .map((element) => (element.widget as Text).data)
      .whereType<String>()
      .toList();
  return int.parse(texts.last);
}

void main() {
  final diagnostics = DiagnosticsService.instance;
  setUp(diagnostics.clearAll);
  tearDown(diagnostics.clearAll);

  testWidgets('Stats tab renders clipboard statistics from the provider',
      (tester) async {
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
      _item(id: 'c', copiedAt: const ['2026-09-17T10:00:00Z']),
    ]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ClipboardProvider>.value(value: provider),
        ],
        child: const MaterialApp(home: Scaffold(body: DiagnosticsBar())),
      ),
    );
    await tester.tap(find.text('Stats'));
    await tester.pumpAndSettle();

    // Clipboard group header and cards use database-wide totals, not loaded page.
    expect(find.text('CLIPBOARD'), findsOneWidget);
    expect(_cardValue(tester, 'Clips'), 1001);
    expect(_cardValue(tester, 'Copy events'), 2345);
    expect(_cardValue(tester, 'Favorites'), 12);
    expect(_cardValue(tester, 'AI analyzed'), 900);

    // Content-type breakdown is present for the seeded clips.
    expect(find.text('Content types'), findsOneWidget);
    expect(find.text('Text'), findsOneWidget);
  });

  testWidgets('Stats tab still renders when no clipboard provider is wired',
      (tester) async {
    // Settings-style engines always provide it, but the panel must not throw
    // if a host engine doesn't.
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: DiagnosticsBar())),
    );
    await tester.tap(find.text('Stats'));
    await tester.pumpAndSettle();

    expect(find.text('CLIPBOARD'), findsNothing);
    expect(find.text('Uptime'), findsOneWidget);
    expect(find.text('Requests'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
