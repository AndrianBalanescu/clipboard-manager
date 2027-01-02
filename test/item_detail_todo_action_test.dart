import 'package:flutter/material.dart';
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
import 'package:clipboard_manager/screens/item_detail_screen.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';

class _FakePb extends PocketBaseService {
  final List<Map<String, dynamic>> todoCreates = [];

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

ClipboardItem _item({String? text, String? file}) {
  final now = DateTime.now();
  return ClipboardItem(
    id: 'clip_1',
    text: text,
    file: file,
    createdAt: now,
    updatedAt: now,
  );
}

Widget _wrap(_FakePb pb, ClipboardItem item, {bool withTodos = true}) {
  final cp = ClipboardProvider(pb, _FakeClipboard(pb));
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<ClipboardProvider>.value(value: cp),
      ChangeNotifierProvider<SettingsProvider>.value(
        value: SettingsProvider(pb),
      ),
      ChangeNotifierProvider<SnippetProvider>(
        create: (_) => SnippetProvider(pb),
      ),
      if (withTodos)
        ChangeNotifierProvider<TodoProvider>(create: (_) => TodoProvider(pb)),
    ],
    child: MaterialApp(home: ItemDetailScreen(item: item)),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('detail screen shows the Add to TODO action for a text clip',
      (tester) async {
    final pb = _FakePb();
    await tester.pumpWidget(_wrap(pb, _item(text: 'buy milk\nand bread')));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.checklist_rtl), findsOneWidget);
    expect(find.byTooltip('Add to TODO: keeps a copy of this text as a task'),
        findsOneWidget);
  });

  testWidgets('Add to TODO from the detail screen snapshots the clip',
      (tester) async {
    final pb = _FakePb();
    await tester.pumpWidget(_wrap(pb, _item(text: 'buy milk\nand bread')));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.checklist_rtl));
    await tester.pumpAndSettle();

    expect(pb.todoCreates, hasLength(1));
    expect(pb.todoCreates.single['title'], 'buy milk');
    expect(pb.todoCreates.single['content'], 'buy milk\nand bread');
    expect(pb.todoCreates.single['clip_id'], 'clip_1');
  });

  testWidgets('Add to TODO is disabled for an image-only clip with no text',
      (tester) async {
    final pb = _FakePb();
    await tester.pumpWidget(
      _wrap(pb, _item(file: 'shot.png')),
    );
    await tester.pumpAndSettle();

    // The button exists but is disabled, with a tooltip explaining why.
    expect(find.byIcon(Icons.checklist_rtl), findsOneWidget);
    expect(
      find.byTooltip('Nothing to add: images stay in clipboard history'),
      findsOneWidget,
    );

    await tester.tap(find.byIcon(Icons.checklist_rtl), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(pb.todoCreates, isEmpty);
  });

  testWidgets('missing TodoProvider is reported instead of crashing',
      (tester) async {
    final pb = _FakePb();
    await tester.pumpWidget(
      _wrap(pb, _item(text: 'plain text'), withTodos: false),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.checklist_rtl));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('TODO list unavailable in this window'), findsOneWidget);
    expect(pb.todoCreates, isEmpty);
  });
}
