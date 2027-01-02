import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/models/dock_layout.dart';
import 'package:clipboard_manager/models/tag.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:clipboard_manager/providers/settings_provider.dart';
import 'package:clipboard_manager/providers/view_provider.dart';
import 'package:clipboard_manager/screens/home_screen.dart';
import 'package:clipboard_manager/screens/snippets_screen.dart';
import 'package:clipboard_manager/screens/tags_screen.dart';
import 'package:clipboard_manager/screens/todos_screen.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:clipboard_manager/providers/snippet_provider.dart';
import 'package:clipboard_manager/providers/todo_provider.dart';
import 'package:clipboard_manager/models/todo_item.dart';
import 'package:clipboard_manager/widgets/clipboard_filter_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePb extends PocketBaseService {
  List<TodoItem> todos = [];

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

  @override
  Future<List<Tag>> getTags() async => [];

  @override
  Future<Tag> createTag(String name, String color) async => Tag(
        id: 'tag_\$name',
        name: name,
        color: color,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
        userId: 'user',
      );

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
  Future<List<TodoItem>> getTodos() async => todos;
}

class _FakeClipboard extends ClipboardService {
  _FakeClipboard(super.pb);

  @override
  void startMonitoring({Duration interval = const Duration(seconds: 1)}) {}

  @override
  Future<void> copyToClipboard(String content) async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // ViewProvider broadcasts dock/pin changes over this channel; without a
    // handler the pending platform reply never arrives and awaits hang.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('clipboard_app/shortcuts'),
      (call) async => null,
    );
  });

  Future<void> pumpPanel(WidgetTester tester) async {
    // Render at the real bottom-dock size (full width, 414 tall). The default
    // 800x600 test surface is narrower than the production panel and would
    // report a footer overflow that cannot happen in the app.
    tester.view.physicalSize = const Size(1728, 414);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pb = _FakePb();
    final cp = ClipboardProvider(pb, _FakeClipboard(pb));
    cp.setItemsForTest([
      ClipboardItem(
        id: 'a',
        text: 'hello',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    ]);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ClipboardProvider>.value(value: cp),
          ChangeNotifierProvider<SettingsProvider>(
            create: (_) => SettingsProvider(pb),
          ),
          ChangeNotifierProvider<ViewProvider>(create: (_) => ViewProvider()),
          ChangeNotifierProvider<SnippetProvider>(
            create: (_) => SnippetProvider(pb),
          ),
          ChangeNotifierProvider<TodoProvider>(
            create: (_) => TodoProvider(pb),
          ),
        ],
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('panel exposes a Library menu', (tester) async {
    await pumpPanel(tester);

    expect(find.byIcon(Icons.library_books_outlined), findsOneWidget);
  });

  testWidgets('Library menu opens the Tags screen', (tester) async {
    await pumpPanel(tester);

    await tester.tap(find.byIcon(Icons.library_books_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tags').last);
    await tester.pumpAndSettle();

    expect(find.byType(TagsScreen), findsOneWidget);
  });

  testWidgets('Library menu opens the Snippets screen', (tester) async {
    await pumpPanel(tester);

    await tester.tap(find.byIcon(Icons.library_books_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Snippets').last);
    await tester.pumpAndSettle();

    expect(find.byType(SnippetsScreen), findsOneWidget);
  });

  testWidgets('Library menu opens the Todos screen', (tester) async {
    await pumpPanel(tester);

    await tester.tap(find.byIcon(Icons.library_books_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Todos').last);
    await tester.pumpAndSettle();

    expect(find.byType(TodosScreen), findsOneWidget);
  });

  testWidgets('Library menu shows the number of open tasks', (tester) async {
    tester.view.physicalSize = const Size(1728, 414);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    final pb = _FakePb()
      ..todos = [
        TodoItem(
            id: 't1', title: 'open', createdAt: now, updatedAt: now),
        TodoItem(
            id: 't2', title: 'doing',
            status: TodoStatus.doing, createdAt: now, updatedAt: now),
        TodoItem(
            id: 't3', title: 'done',
            status: TodoStatus.done, createdAt: now, updatedAt: now),
      ];
    final cp = ClipboardProvider(pb, _FakeClipboard(pb));
    final todos = TodoProvider(pb);
    await todos.loadTodos();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ClipboardProvider>.value(value: cp),
          ChangeNotifierProvider<SettingsProvider>(
            create: (_) => SettingsProvider(pb),
          ),
          ChangeNotifierProvider<ViewProvider>(create: (_) => ViewProvider()),
          ChangeNotifierProvider<SnippetProvider>(
            create: (_) => SnippetProvider(pb),
          ),
          ChangeNotifierProvider<TodoProvider>.value(value: todos),
        ],
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.library_books_outlined));
    await tester.pumpAndSettle();

    // Two open tasks (open + doing); the done one does not count.
    expect(find.text('Todos'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
  });

  testWidgets('footer survives the narrow vertical side dock without overflow',
      (tester) async {
    SharedPreferences.setMockInitialValues({dockOrientationPrefsKey: 'right'});
    tester.view.physicalSize = const Size(420, 1050);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pb = _FakePb();
    final cp = ClipboardProvider(pb, _FakeClipboard(pb));
    cp.setItemsForTest([
      ClipboardItem(
        id: 'a',
        text: 'hello',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    ]);
    final vp = ViewProvider();
    await vp.setDockOrientation(DockOrientation.right);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ClipboardProvider>.value(value: cp),
          ChangeNotifierProvider<SettingsProvider>(
            create: (_) => SettingsProvider(pb),
          ),
          ChangeNotifierProvider<ViewProvider>.value(value: vp),
          ChangeNotifierProvider<SnippetProvider>(
            create: (_) => SnippetProvider(pb),
          ),
          ChangeNotifierProvider<TodoProvider>(
            create: (_) => TodoProvider(pb),
          ),
        ],
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // The side dock keeps search and filters reachable.
    expect(find.text('Filter'), findsOneWidget);
    expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
    expect(find.byIcon(Icons.library_books_outlined), findsOneWidget);
  });

  testWidgets('panel filter action opens the tag and type filter panel',
      (tester) async {
    await pumpPanel(tester);

    final filterChip = find.text('Filter');
    expect(filterChip, findsOneWidget);
    await tester.ensureVisible(filterChip);
    await tester.pumpAndSettle();
    await tester.tap(filterChip);
    await tester.pumpAndSettle();

    expect(find.byType(ClipboardFilterPanel), findsOneWidget);
    expect(find.text('Filter Clips'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Images'), findsOneWidget);
    expect(find.text('Tags'), findsOneWidget);
  });
}
