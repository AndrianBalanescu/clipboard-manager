import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:clipboard_manager/providers/settings_provider.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:clipboard_manager/widgets/clipboard_item_card.dart';
import 'package:clipboard_manager/widgets/code_block_preview.dart';

class MockPocketBaseService extends PocketBaseService {
  @override
  Future<void> initialize({String? url, String? dataDir}) async {
    // Do nothing
  }

  @override
  Future<Map<String, dynamic>> getAppSettings() async => {
        'ai_enabled': true,
        'ai_provider': 'openrouter',
        'openrouter_api_key': 'test-key',
        'ai_model': 'test-model',
        'history_limit': 500,
        'retention_days': 0,
      };

  @override
  Future<List<ClipboardItem>> getClipboardItems({
    int page = 1,
    int perPage = 50,
    String? filter,
    String? sort,
    String? search,
  }) async => [];
}

class MockClipboardService extends ClipboardService {
  MockClipboardService(super.pb);

  @override
  void startMonitoring({Duration interval = const Duration(seconds: 1)}) {}

  @override
  Future<void> copyToClipboard(String content) async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Widget wrapWithTheme(
    Widget child, {
    bool isDark = false,
    SettingsProvider? settings,
    ClipboardProvider? clipboard,
  }) {
    final mockPb = MockPocketBaseService();
    final mockClip = MockClipboardService(mockPb);

    return MultiProvider(
      providers: [
        ChangeNotifierProvider<SettingsProvider>(
          create: (_) => settings ?? SettingsProvider(mockPb),
        ),
        ChangeNotifierProvider<ClipboardProvider>(
          create: (_) => clipboard ?? ClipboardProvider(mockPb, mockClip),
        ),
      ],
      child: MaterialApp(
        theme: isDark ? ThemeData.dark() : ThemeData.light(),
        home: Scaffold(
          body: child,
        ),
      ),
    );
  }

  group('CodeBlockPreview edge-to-edge layout & corner badge', () {
    testWidgets('renders code preview with FaIcon corner badge and no header bar', (tester) async {
      const pythonSnippet = '''def hello_world():
    print("Hello from Python!")
''';

      await tester.pumpWidget(
        wrapWithTheme(
          const CodeBlockPreview(
            code: pythonSnippet,
            language: 'python',
            isDark: true,
            isGridView: true,
          ),
          isDark: true,
        ),
      );

      // Verify FaIcon is present for language badge
      expect(find.byType(FaIcon), findsOneWidget);

      // Verify there is no old header row with plain text "python" title
      // The only place "PYTHON" appears is inside the Tooltip widget
      final tooltipFinder = find.byType(Tooltip);
      expect(tooltipFinder, findsOneWidget);
      final tooltip = tester.widget<Tooltip>(tooltipFinder);
      expect(tooltip.message, 'PYTHON');

      // Verify code content rendered via RichText (null-safe highlight path)
      expect(find.byType(RichText), findsWidgets);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is RichText &&
              widget.text.toPlainText().contains('hello_world'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('renders different language corner icons (js, dart, rust)', (tester) async {
      for (final lang in ['js', 'dart', 'rust']) {
        await tester.pumpWidget(
          wrapWithTheme(
            CodeBlockPreview(
              code: 'let x = 42;',
              language: lang,
              isDark: false,
            ),
          ),
        );

        expect(find.byType(FaIcon), findsOneWidget);
        final tooltip = tester.widget<Tooltip>(find.byType(Tooltip));
        expect(tooltip.message, lang.toUpperCase());
      }
    });
  });

  group('ClipboardItemCard edge-to-edge structure', () {
    testWidgets('renders edge-to-edge without outer card-level padding', (tester) async {
      final item = ClipboardItem(
        id: 'test-card-1',
        text: 'def greet():\n    return "hi"',
        copiedAt: ['2026-09-03T10:00:00Z'], // List<String> as expected by model
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      await tester.pumpWidget(
        wrapWithTheme(
          SizedBox(
            width: 320,
            height: 240,
            child: ClipboardItemCard(
              item: item,
              isGridView: true,
              onCopy: () {},
              onDetail: () {},
              onEdit: () {},
              onDelete: () {},
            ),
          ),
        ),
      );

      // Verify the outer card container uses Clip.antiAlias for clean edge-to-edge corners
      final containerFinder = find.byWidgetPredicate(
        (w) => w is Container && w.clipBehavior == Clip.antiAlias,
      );
      expect(containerFinder, findsOneWidget);

      // Verify InkWell has Column as direct child without an outer Padding(all: 6)
      final inkWellFinder = find.descendant(
        of: containerFinder,
        matching: find.byType(InkWell),
      );
      expect(inkWellFinder, findsWidgets);
      final inkWell = tester.widget<InkWell>(inkWellFinder.first);
      expect(inkWell.child is Column, isTrue);

      // Verify bottom toolbar is rendered
      expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
      expect(find.byIcon(Icons.delete_outline), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('renders plain text edge-to-edge in list view', (tester) async {
      final item = ClipboardItem(
        id: 'test-card-2',
        text: 'This is a simple clipboard item note.',
        copiedAt: ['2026-09-03T10:00:00Z'], // List<String>
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      await tester.pumpWidget(
        wrapWithTheme(
          ClipboardItemCard(
            item: item,
            isGridView: false,
            onCopy: () {},
            onDetail: () {},
            onEdit: () {},
            onDelete: () {},
          ),
        ),
      );

      expect(find.text('This is a simple clipboard item note.'), findsOneWidget);
      final containerFinder = find.byWidgetPredicate(
        (w) => w is Container && w.clipBehavior == Clip.antiAlias,
      );
      expect(containerFinder, findsOneWidget);
      final inkWellFinder = find.descendant(
        of: containerFinder,
        matching: find.byType(InkWell),
      );
      expect(inkWellFinder, findsWidgets);
      final inkWell = tester.widget<InkWell>(inkWellFinder.first);
      expect(inkWell.child is Column, isTrue);

      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('single tap triggers onCopy callback', (tester) async {
      int copyCount = 0;
      int detailCount = 0;

      final item = ClipboardItem(
        id: 'tap-card-1',
        text: 'Tap test item',
        copiedAt: ['2026-09-03T10:00:00Z'],
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      await tester.pumpWidget(
        wrapWithTheme(
          ClipboardItemCard(
            item: item,
            isGridView: true,
            onCopy: () => copyCount++,
            onDetail: () => detailCount++,
            onEdit: () {},
            onDelete: () {},
          ),
        ),
      );

      await tester.tap(find.text('Tap test item'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(copyCount, 1);
      expect(detailCount, 0);
    });

    testWidgets('double tap triggers onDetail callback', (tester) async {
      int copyCount = 0;
      int detailCount = 0;

      final item = ClipboardItem(
        id: 'tap-card-2',
        text: 'Double tap test item',
        copiedAt: ['2026-09-03T10:00:00Z'],
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      await tester.pumpWidget(
        wrapWithTheme(
          ClipboardItemCard(
            item: item,
            isGridView: true,
            onCopy: () => copyCount++,
            onDetail: () => detailCount++,
            onEdit: () {},
            onDelete: () {},
          ),
        ),
      );

      await tester.tap(find.text('Double tap test item'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('Double tap test item'));
      await tester.pumpAndSettle();

      expect(detailCount, 1);
    });
  });
}
