import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/models/todo_item.dart';
import 'package:clipboard_manager/providers/todo_provider.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';

/// In-memory todo backend. Mirrors the exact bodies the real service sends so
/// the assertions below cover the wire contract, not just provider state.
class _FakePb extends PocketBaseService {
  final List<TodoItem> stored = [];
  final List<Map<String, dynamic>> createBodies = [];
  final List<Map<String, dynamic>> updateBodies = [];
  final List<String> deletedIds = [];
  bool failNextWrite = false;
  int _counter = 0;

  @override
  Future<void> initialize({String? url, String? dataDir}) async {}

  @override
  Future<List<TodoItem>> getTodos() async => List<TodoItem>.from(stored);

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
    createBodies.add({
      'title': title,
      'content': content,
      'status': status.name,
      'due_at': dueAt,
      'priority': priority,
      'sort_order': sortOrder,
      'clip_id': clipId,
    });
    if (failNextWrite) {
      failNextWrite = false;
      throw Exception('create failed');
    }
    final now = DateTime.now();
    final item = TodoItem(
      id: 'todo_${++_counter}',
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

  @override
  Future<TodoItem> updateTodo(String id, Map<String, dynamic> data) async {
    updateBodies.add({'id': id, ...data});
    if (failNextWrite) {
      failNextWrite = false;
      throw Exception('update failed');
    }
    final index = stored.indexWhere((t) => t.id == id);
    final current = stored[index];
    final doneAtRaw = data['done_at'];
    final doneAt = doneAtRaw is String ? _parseDate(doneAtRaw) : current.doneAt;
    // Mirror the service: clearing a date sends an empty string, which must
    // land as null rather than keep the old value.
    final dueAt = data.containsKey('due_at')
        ? _parseDate(data['due_at'])
        : current.dueAt;
    final updated = current.copyWith(
      title: data['title'] as String? ?? current.title,
      content: data['content'] as String? ?? current.content,
      status: data['status'] == null
          ? current.status
          : TodoStatus.fromWire(data['status']),
      dueAt: dueAt,
      priority: (data['priority'] as num?)?.toInt() ?? current.priority,
      sortOrder: (data['sort_order'] as num?)?.toDouble() ?? current.sortOrder,
      doneAt: doneAt,
    );
    stored[index] = updated;
    return updated;
  }

  DateTime? _parseDate(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) return null;
    return DateTime.tryParse(raw)?.toLocal();
  }

  @override
  Future<void> deleteTodo(String id) async {
    deletedIds.add(id);
    if (failNextWrite) {
      failNextWrite = false;
      throw Exception('delete failed');
    }
    stored.removeWhere((t) => t.id == id);
  }
}

void main() {
  late _FakePb pb;
  late TodoProvider provider;

  setUp(() {
    pb = _FakePb();
    provider = TodoProvider(pb);
  });

  test('addFromClipboardContent snapshots the full text and title from line 1',
      () async {
    final created = await provider.addFromClipboardContent(
      '{"id": 1}\nsecond line',
      clipId: 'clip_abc',
    );

    expect(created, isNotNull);
    expect(created!.title, '{"id": 1}');
    expect(created.content, '{"id": 1}\nsecond line');
    expect(created.clipId, 'clip_abc');
    expect(pb.createBodies.single['content'], '{"id": 1}\nsecond line');
  });

  test('addFromClipboardContent rejects blank content', () async {
    final created = await provider.addFromClipboardContent('   \n  ');
    expect(created, isNull);
    expect(pb.createBodies, isEmpty);
  });

  test('new tasks are inserted on top of the section order', () async {
    await provider.addTodo(title: 'first');
    await provider.addTodo(title: 'second');

    final order = provider.itemsIn(TodoSection.someday);
    expect(order.map((t) => t.title).toList(), ['second', 'first']);
    expect(pb.createBodies[1]['sort_order'] as double,
        lessThan(pb.createBodies[0]['sort_order'] as double));
  });

  test('cycleStatus walks open → doing → done and sets doneAt', () async {
    final todo = (await provider.addTodo(title: 'x'))!;

    await provider.cycleStatus(todo);
    expect(provider.todos.single.status, TodoStatus.doing);

    await provider.cycleStatus(provider.todos.single);
    expect(provider.todos.single.status, TodoStatus.done);
    expect(provider.todos.single.doneAt, isNotNull);
    expect(pb.updateBodies.last['done_at'], isNotEmpty);

    await provider.cycleStatus(provider.todos.single);
    expect(provider.todos.single.status, TodoStatus.open);
    expect(pb.updateBodies.last['done_at'], '');
  });

  test('failed status update reverts the optimistic change', () async {
    final todo = (await provider.addTodo(title: 'x'))!;
    pb.failNextWrite = true;

    await provider.setStatus(todo, TodoStatus.done);

    expect(provider.todos.single.status, TodoStatus.open);
    expect(provider.error, isNotNull);
  });

  test('itemsIn sorts done tasks newest-finished-first', () async {
    final a = (await provider.addTodo(title: 'a'))!;
    final b = (await provider.addTodo(title: 'b'))!;

    await provider.setStatus(a, TodoStatus.done);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await provider.setStatus(b, TodoStatus.done);

    final done = provider.itemsIn(TodoSection.done);
    expect(done.map((t) => t.title).toList(), ['b', 'a']);
  });

  test('applyReorder persists the new sort order', () async {
    final a = (await provider.addTodo(title: 'a'))!;
    final b = (await provider.addTodo(title: 'b'))!;
    final c = (await provider.addTodo(title: 'c'))!;

    // Currently c, b, a (top-down). Move a to the top.
    final reordered = [a, c, b];
    await provider.applyReorder(reordered);

    final order = provider.itemsIn(TodoSection.someday);
    expect(order.map((t) => t.title).toList(), ['a', 'c', 'b']);
    final sorts = {
      for (final update in pb.updateBodies)
        if (update.containsKey('sort_order')) update['id']: update['sort_order']
    };
    // `a` already sat at sort order 0, so it is not rewritten; the two that
    // moved are.
    expect(sorts.containsKey(a.id), isFalse);
    expect(sorts[c.id], 1.0);
    expect(sorts[b.id], 2.0);
  });

  test('deleteTodo removes the task and restores it when the write fails',
      () async {
    final todo = (await provider.addTodo(title: 'x'))!;
    pb.failNextWrite = true;

    await provider.deleteTodo(todo.id);

    expect(provider.todos, hasLength(1));
    expect(provider.error, isNotNull);
  });

  test('openCount ignores done tasks', () async {
    final a = (await provider.addTodo(title: 'a'))!;
    await provider.addTodo(title: 'b');
    await provider.setStatus(a, TodoStatus.done);

    expect(provider.openCount, 1);
  });

  test('clearing a due date persists an empty value and drops it locally',
      () async {
    final todo = (await provider.addTodo(
      title: 'dated',
      dueAt: DateTime.utc(2026, 5, 1),
    ))!;
    expect(provider.todos.single.dueAt, isNotNull);

    await provider.updateTodo(todo.copyWith(dueAt: null));

    expect(provider.todos.single.dueAt, isNull);
    expect(pb.updateBodies.last['due_at'], '');
  });
}
