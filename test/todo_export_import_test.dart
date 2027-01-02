import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/models/todo_item.dart';

/// Pins the JSON backup shape for tasks (`TodoItem.toExportJson` /
/// `TodoItem.fromExportJson`). The file dialog itself cannot run in a unit
/// test, so this exercises the exact two functions ExportImportService calls.
void main() {
  TodoItem sample({
    String title = 'Ship it',
    String content = 'line one\nline two',
    TodoStatus status = TodoStatus.doing,
    DateTime? dueAt,
    int priority = 2,
    double sortOrder = -1.5,
    DateTime? doneAt,
  }) {
    final created = DateTime.utc(2026, 3, 1);
    return TodoItem(
      id: 't1',
      title: title,
      content: content,
      status: status,
      dueAt: dueAt,
      priority: priority,
      sortOrder: sortOrder,
      doneAt: doneAt,
      createdAt: created,
      updatedAt: created,
    );
  }

  test('export map round-trips through JSON', () {
    final todo = sample(dueAt: DateTime.utc(2026, 4, 2, 9));
    final decoded =
        jsonDecode(jsonEncode(todo.toExportJson())) as Map<String, dynamic>;

    expect(decoded['title'], 'Ship it');
    expect(decoded['content'], 'line one\nline two');
    expect(decoded['status'], 'doing');
    expect(decoded['due_at'], '2026-04-02T09:00:00.000Z');
    expect(decoded['priority'], 2);
    expect(decoded['sort_order'], -1.5);
    expect(decoded.containsKey('done_at'), isFalse);
  });

  test('fromExportJson restores every field', () {
    final source = sample(
      status: TodoStatus.done,
      dueAt: DateTime.utc(2026, 4, 2, 9),
      doneAt: DateTime.utc(2026, 4, 3, 12),
    );

    final restored = TodoItem.fromExportJson(source.toExportJson())!;

    expect(restored.title, 'Ship it');
    expect(restored.content, 'line one\nline two');
    expect(restored.status, TodoStatus.done);
    expect(restored.priority, 2);
    expect(restored.sortOrder, -1.5);
    expect(restored.dueAt!.toUtc(), DateTime.utc(2026, 4, 2, 9));
    expect(restored.doneAt!.toUtc(), DateTime.utc(2026, 4, 3, 12));
  });

  test('fromExportJson trims the title and rejects a blank one', () {
    expect(
      TodoItem.fromExportJson({'title': '  Trim me  '})!.title,
      'Trim me',
    );
    expect(TodoItem.fromExportJson({'title': '   '}), isNull);
    expect(TodoItem.fromExportJson({}), isNull);
  });

  test('fromExportJson tolerates missing optional fields', () {
    final restored = TodoItem.fromExportJson({'title': 'bare'})!;

    expect(restored.content, '');
    expect(restored.status, TodoStatus.open);
    expect(restored.dueAt, isNull);
    expect(restored.doneAt, isNull);
    expect(restored.priority, 0);
    expect(restored.sortOrder, 0);
  });

  test('a backup always carries created_at even when restored without one',
      () {
    final restored = TodoItem.fromExportJson({'title': 'bare'})!;
    expect(restored.toExportJson()['created_at'], isA<String>());
  });
}
