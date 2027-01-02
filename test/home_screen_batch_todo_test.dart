import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/models/tag.dart';
import 'package:clipboard_manager/models/todo_item.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:clipboard_manager/providers/settings_provider.dart';
import 'package:clipboard_manager/providers/snippet_provider.dart';
import 'package:clipboard_manager/providers/todo_provider.dart';
import 'package:clipboard_manager/providers/view_provider.dart';
import 'package:clipboard_manager/screens/home_screen.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';

class _FakePb extends PocketBaseService {
  final List<Map<String, dynamic>> todoCreates = [];
  List<ClipboardItem> items = [];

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
      items;

  @override
  Future<TodoItem> createTodo({
    required String title,
    String content = '',
    TodoStatus status = TodoStatus.open,
    DateTime? dueAt,
    int priority = 0,
    double? sortOrder,
    String? clipId,
  }) async {
    todoCreates.add({
      'title': title,
      'content': content,
      'clip_id': clipId,
    });
    final now = DateTime.now();
    return TodoItem(
      id: 'todo_${todoCreates.length}',
      title: title,
      content: content,
      clipId: clipId,
      createdAt: now,
      updatedAt: now,
    );
  }
}

class _FakeClipboard extends ClipboardService {
  _FakeClipboard(super.pb);

  @override
  void startMonitoring({Duration interval = const Duration(seconds: 1)}) {}

  @override
  Future<void> copyToClipboard(String content) async {}
}

ClipboardItem _item(String id, String? text, {String? file}) {
  final now = DateTime.now();
  return ClipboardItem(
    id: id,
    text: text,
    file: file,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('clipboard_app/shortcuts'),
      (call) async => null,
    );
  });

  Future<_FakePb> pumpHome(
    WidgetTester tester, {
    required List<ClipboardItem> items,
  }) async {
    tester.view.physicalSize = const Size(1728, 414);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pb = _FakePb()..items = items;
    final cp = ClipboardProvider(pb, _FakeClipboard(pb));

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
    return pb;
  }

  testWidgets('selection bar exposes a TODO action that adds selected clips',
      (tester) async {
    final pb = await pumpHome(tester, items: [
      _item('c1', 'first task\nbody'),
      _item('c2', 'second task', file: null),
      _item('c3', null, file: 'shot.png'), // image-only, must be skipped
    ]);

    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Select All'));
    await tester.pumpAndSettle();

    expect(find.text('TODO'), findsOneWidget);
    await tester.tap(find.text('TODO'));
    await tester.pumpAndSettle();

    expect(pb.todoCreates, hasLength(2));
    expect(pb.todoCreates.map((c) => c['title']),
        ['first task', 'second task']);
    expect(pb.todoCreates.map((c) => c['clip_id']), ['c1', 'c2']);
    expect(
      find.text('Added 2 to TODO (1 skipped — no text)'),
      findsOneWidget,
    );
  });

  testWidgets('batch bar with the TODO button does not overflow a narrow dock',
      (tester) async {
    final pb = _FakePb()..items = [_item('c1', 'first task')];
    final cp = ClipboardProvider(pb, _FakeClipboard(pb));
    // Force selection mode from the provider: the narrow dock has no Select
    // pill, but the bar can still be on screen (dock resized while selecting).
    cp.toggleSelectionMode();
    cp.toggleItemSelection('c1');

    tester.view.physicalSize = const Size(420, 1050);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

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

    expect(tester.takeException(), isNull);
    expect(find.text('TODO'), findsOneWidget);
  });
}
