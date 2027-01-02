import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:clipboard_manager/models/todo_item.dart';
import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/models/tag.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:clipboard_manager/providers/todo_provider.dart';
import 'package:clipboard_manager/screens/item_detail_screen.dart';
import 'package:clipboard_manager/screens/todos_screen.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';

class _FakePb extends PocketBaseService {
  List<TodoItem> stored;

  _FakePb(this.stored);

  @override
  Future<void> initialize({String? url, String? dataDir}) async {}

  @override
  Future<List<TodoItem>> getTodos() async => List<TodoItem>.from(stored);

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
  Future<TodoItem> updateTodo(String id, Map<String, dynamic> data) async {
    final index = stored.indexWhere((t) => t.id == id);
    final current = stored[index];
    // Apply every field the real service accepts, otherwise a screen test
    // passes while the edit is silently dropped.
    DateTime? date(Object? raw) {
      if (raw is! String || raw.trim().isEmpty) return null;
      return DateTime.tryParse(raw)?.toLocal();
    }
    final updated = current.copyWith(
      title: data['title'] as String? ?? current.title,
      content: data['content'] as String? ?? current.content,
      status: data['status'] == null
          ? current.status
          : TodoStatus.fromWire(data['status']),
      dueAt: data.containsKey('due_at') ? date(data['due_at']) : current.dueAt,
      priority: (data['priority'] as num?)?.toInt() ?? current.priority,
      sortOrder: (data['sort_order'] as num?)?.toDouble() ?? current.sortOrder,
    );
    stored[index] = updated;
    return updated;
  }

  @override
  Future<void> deleteTodo(String id) async {
    stored.removeWhere((t) => t.id == id);
  }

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
    final now = DateTime.now();
    final item = TodoItem(
      id: 'new_${stored.length}',
      title: title,
      content: content,
      status: status,
      dueAt: dueAt,
      priority: priority,
      sortOrder: sortOrder ?? 0,
      clipId: clipId,
      createdAt: now,
      updatedAt: now,
    );
    stored.add(item);
    return item;
  }
}

TodoItem _task(
  String id,
  String title, {
  TodoStatus status = TodoStatus.open,
  DateTime? dueAt,
  double sortOrder = 0,
  String content = '',
  String? clipId,
}) {
  final now = DateTime.now();
  return TodoItem(
    id: id,
    title: title,
    content: content,
    clipId: clipId,
    status: status,
    dueAt: dueAt,
    sortOrder: sortOrder,
    createdAt: now,
    updatedAt: now,
  );
}

Widget _wrap(List<TodoItem> items) {
  return _wrapWith(_FakePb(items));
}

Widget _wrapWith(_FakePb pb) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<TodoProvider>(create: (_) => TodoProvider(pb)),
      ChangeNotifierProvider<ClipboardProvider>(
        create: (_) => ClipboardProvider(pb, _FakeClipboard(pb)),
      ),
    ],
    child: const MaterialApp(home: TodosScreen()),
  );
}

class _FakeClipboard extends ClipboardService {
  _FakeClipboard(super.pb);

  @override
  void startMonitoring({Duration interval = const Duration(seconds: 1)}) {}

  @override
  Future<void> copyToClipboard(String content) async {}
}

void main() {
  testWidgets('shows overdue, today and no-date sections with counts',
      (tester) async {
    final now = DateTime.now();
    await tester.pumpWidget(_wrap([
      _task('a', 'Pay the invoice',
          dueAt: now.subtract(const Duration(days: 2)), sortOrder: 0),
      _task('b', 'Call the bank', dueAt: now, sortOrder: 1),
      _task('c', 'Read the docs', sortOrder: 2),
    ]));
    await tester.pumpAndSettle();

    expect(find.text('Overdue (1)'), findsOneWidget);
    expect(find.text('Today (1)'), findsOneWidget);
    expect(find.text('No date (1)'), findsOneWidget);
    expect(find.text('Pay the invoice'), findsOneWidget);
    expect(find.text('Call the bank'), findsOneWidget);
    expect(find.text('Read the docs'), findsOneWidget);
  });

  testWidgets('tapping the status icon cycles a task to in progress',
      (tester) async {
    await tester.pumpWidget(_wrap([
      _task('a', 'Solo task', sortOrder: 0),
    ]));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.radio_button_unchecked), findsOneWidget);
    await tester.tap(find.byIcon(Icons.radio_button_unchecked));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.timelapse_rounded), findsOneWidget);
  });

  testWidgets('done tasks are collapsed behind a Done header', (tester) async {
    await tester.pumpWidget(_wrap([
      _task('a', 'Finished thing', status: TodoStatus.done),
    ]));
    await tester.pumpAndSettle();

    expect(find.text('Done (1)'), findsOneWidget);
    expect(find.text('Finished thing'), findsNothing);

    await tester.tap(find.text('Done (1)'));
    await tester.pumpAndSettle();

    expect(find.text('Finished thing'), findsOneWidget);
  });

  testWidgets('dragging a task updates the order and persists it',
      (tester) async {
    final pb = _FakePb([
      _task('a', 'Second by order', sortOrder: 0),
      _task('b', 'First by order', sortOrder: 1),
      _task('c', 'Third by order', sortOrder: 2),
    ]);
    await tester.pumpWidget(_wrapWith(pb));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.drag_handle), findsNWidgets(3));

    // Drag the bottom task (index 2) up to the top of the section. The moves
    // are incremental: a single jump does not produce the drag updates the
    // reorderable list needs to start a drag.
    final handles = find.byIcon(Icons.drag_handle);
    final gesture = await tester.startGesture(tester.getCenter(handles.at(2)));
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 4; i++) {
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    // The persisted order changed: 'Third by order' is now first.
    final ordered = List<TodoItem>.from(pb.stored)
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    expect(ordered.first.title, 'Third by order');
    expect(ordered.map((t) => t.title).toList(),
        ['Third by order', 'Second by order', 'First by order']);
  });

  testWidgets('empty list shows the empty state', (tester) async {
    await tester.pumpWidget(_wrap([]));
    await tester.pumpAndSettle();

    expect(find.text('No tasks yet'), findsOneWidget);
    expect(find.text('Add Task'), findsOneWidget);
  });

  testWidgets('the add dialog creates a task with the chosen priority',
      (tester) async {
    final pb = _FakePb([]);
    await tester.pumpWidget(_wrapWith(pb));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add Task'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).first, 'Write the docs');
    await tester.enterText(find.byType(TextFormField).at(1), 'details here');
    await tester.tap(find.text('Urgent'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();

    expect(pb.stored, hasLength(1));
    expect(pb.stored.single.title, 'Write the docs');
    expect(pb.stored.single.content, 'details here');
    expect(pb.stored.single.priority, 2);
    // Urgent priority renders the red priority-high icon on the row.
    expect(find.byIcon(Icons.priority_high_rounded), findsOneWidget);
  });

  testWidgets('the add dialog refuses an empty title', (tester) async {
    final pb = _FakePb([]);
    await tester.pumpWidget(_wrapWith(pb));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add Task'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();

    // Validation blocks creation and the dialog stays open.
    expect(pb.stored, isEmpty);
    expect(find.text('Required'), findsOneWidget);
  });

  testWidgets('editing a task updates its title', (tester) async {
    final pb = _FakePb([_task('a', 'Old title', sortOrder: 0)]);
    await tester.pumpWidget(_wrapWith(pb));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).first, 'New title');
    await tester.tap(find.widgetWithText(FilledButton, 'Update'));
    await tester.pumpAndSettle();

    expect(pb.stored.single.title, 'New title');
  });

  testWidgets('Open source clip is only offered when the task has a clipId',
      (tester) async {
    final pb = _FakePb([_task('a', 'From a clip', clipId: 'clip_1')]);
    await tester.pumpWidget(_wrapWith(pb));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle();
    expect(find.text('Open source clip'), findsOneWidget);
  });

  testWidgets('Open source clip reports a pruned clip instead of failing',
      (tester) async {
    final pb = _FakePb([_task('a', 'Old task', clipId: 'clip_gone')]);
    await tester.pumpWidget(_wrapWith(pb));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open source clip'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(
      find.text('Source clip is no longer in history '
          '(pruned by history limit or retention)'),
      findsOneWidget,
    );
    expect(find.byType(ItemDetailScreen), findsNothing);
  });

  testWidgets('Open source clip opens the clip detail when the clip exists',
      (tester) async {
    final pb = _FakePb([_task('a', 'From a clip', clipId: 'clip_1')]);
    final clipboard = ClipboardProvider(pb, _FakeClipboard(pb));
    final item = ClipboardItem(
      id: 'clip_1',
      text: 'the original clip text',
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
    clipboard.setItemsForTest([item]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<TodoProvider>(create: (_) => TodoProvider(pb)),
          ChangeNotifierProvider<ClipboardProvider>.value(value: clipboard),
        ],
        child: const MaterialApp(home: TodosScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open source clip'));
    await tester.pumpAndSettle();

    expect(find.byType(ItemDetailScreen), findsOneWidget);
    expect(find.text('the original clip text'), findsWidgets);
  });
}
