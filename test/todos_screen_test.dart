import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:clipboard_manager/models/todo_item.dart';
import 'package:clipboard_manager/providers/todo_provider.dart';
import 'package:clipboard_manager/screens/todos_screen.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';

class _FakePb extends PocketBaseService {
  List<TodoItem> stored;

  _FakePb(this.stored);

  @override
  Future<void> initialize({String? url, String? dataDir}) async {}

  @override
  Future<List<TodoItem>> getTodos() async => List<TodoItem>.from(stored);

  @override
  Future<TodoItem> updateTodo(String id, Map<String, dynamic> data) async {
    final index = stored.indexWhere((t) => t.id == id);
    final current = stored[index];
    final updated = current.copyWith(
      status: data['status'] == null
          ? current.status
          : TodoStatus.fromWire(data['status']),
    );
    stored[index] = updated;
    return updated;
  }

  @override
  Future<void> deleteTodo(String id) async {
    stored.removeWhere((t) => t.id == id);
  }
}

TodoItem _task(
  String id,
  String title, {
  TodoStatus status = TodoStatus.open,
  DateTime? dueAt,
  double sortOrder = 0,
  String content = '',
}) {
  final now = DateTime.now();
  return TodoItem(
    id: id,
    title: title,
    content: content,
    status: status,
    dueAt: dueAt,
    sortOrder: sortOrder,
    createdAt: now,
    updatedAt: now,
  );
}

Widget _wrap(List<TodoItem> items) {
  final pb = _FakePb(items);
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<TodoProvider>(create: (_) => TodoProvider(pb)),
    ],
    child: const MaterialApp(home: TodosScreen()),
  );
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

  testWidgets('two tasks in one section render through the reorderable list',
      (tester) async {
    await tester.pumpWidget(_wrap([
      _task('a', 'Second by order', sortOrder: 0),
      _task('b', 'First by order', sortOrder: 1),
      _task('c', 'Third by order', sortOrder: 2),
    ]));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Second by order'), findsOneWidget);
    expect(find.text('First by order'), findsOneWidget);
    expect(find.byIcon(Icons.drag_handle), findsNWidgets(3));
  });

  testWidgets('empty list shows the empty state', (tester) async {
    await tester.pumpWidget(_wrap([]));
    await tester.pumpAndSettle();

    expect(find.text('No tasks yet'), findsOneWidget);
    expect(find.text('Add Task'), findsOneWidget);
  });
}
