import 'package:flutter/foundation.dart';
import '../models/todo_item.dart';
import '../services/pocketbase_service.dart';
import '../services/diagnostics_service.dart';

/// State for the TODO list: tasks are independent of clipboard history and
/// hold their own content snapshot, so retention pruning of `clipboard`
/// records cannot delete them.
class TodoProvider with ChangeNotifier {
  final PocketBaseService _pocketBaseService;

  List<TodoItem> _todos = [];
  bool _isLoading = false;
  String? _error;

  TodoProvider(this._pocketBaseService);

  List<TodoItem> get todos => _todos;
  bool get isLoading => _isLoading;
  String? get error => _error;

  int get openCount => _todos.where((t) => !t.status.isDone).length;

  Future<void> loadTodos() async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      _todos = await _pocketBaseService.getTodos();
      _sortAll();
    } catch (e) {
      _error = e.toString();
      DiagnosticsService.instance.warn('todos', 'Could not load todos',
          error: e);
    }
    _isLoading = false;
    notifyListeners();
  }

  /// Tasks in [section], in display order.
  ///
  /// Open sections keep the persisted [TodoItem.sortOrder] ascending (new
  /// tasks are inserted with a smaller order, so they land on top). The done
  /// section is newest-finished-first instead — reordering finished work has
  /// no meaning.
  List<TodoItem> itemsIn(TodoSection section, {DateTime? now}) {
    final at = now ?? DateTime.now();
    final list = _todos.where((t) => t.sectionFor(at) == section).toList();
    if (section == TodoSection.done) {
      list.sort((a, b) {
        final ad = a.doneAt ?? a.updatedAt;
        final bd = b.doneAt ?? b.updatedAt;
        return bd.compareTo(ad);
      });
    } else {
      list.sort((a, b) {
        final order = a.sortOrder.compareTo(b.sortOrder);
        if (order != 0) return order;
        return a.createdAt.compareTo(b.createdAt);
      });
    }
    return list;
  }

  Future<TodoItem?> addTodo({
    required String title,
    String content = '',
    DateTime? dueAt,
    int priority = 0,
    String? clipId,
  }) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return null;
    try {
      final sortOrder = _nextTopSortOrder();
      final created = await _pocketBaseService.createTodo(
        title: trimmed,
        content: content,
        dueAt: dueAt,
        priority: priority,
        sortOrder: sortOrder,
        clipId: clipId,
      );
      _todos.add(created);
      _sortAll();
      notifyListeners();
      return created;
    } catch (e) {
      _error = e.toString();
      DiagnosticsService.instance.warn('todos', 'Could not create todo',
          error: e);
      notifyListeners();
      return null;
    }
  }

  /// Creates a task from clipboard content, taking the first non-empty line
  /// as the title and the whole text as the snapshot.
  Future<TodoItem?> addFromClipboardContent(
    String content, {
    String? clipId,
  }) async {
    final title = TodoItem.titleFromContent(content);
    if (title.isEmpty) return null;
    return addTodo(title: title, content: content, clipId: clipId);
  }

  /// Cycles open → doing → done → open and persists the change.
  Future<void> cycleStatus(TodoItem todo) async {
    await setStatus(todo, todo.status.next);
  }

  Future<void> setStatus(TodoItem todo, TodoStatus status) async {
    final doneAt = status.isDone ? (todo.doneAt ?? DateTime.now()) : null;
    final optimistic = todo.copyWith(status: status, doneAt: doneAt);
    _replace(optimistic);
    notifyListeners();
    try {
      final updated = await _pocketBaseService.updateTodo(todo.id, {
        'status': status.name,
        'done_at': doneAt?.toUtc().toIso8601String() ?? '',
      });
      _replace(updated);
    } catch (e) {
      _error = e.toString();
      DiagnosticsService.instance.warn('todos', 'Could not update todo status',
          error: e);
      _replace(todo); // revert optimistic state
    }
    notifyListeners();
  }

  Future<void> updateTodo(TodoItem todo) async {
    final optimistic = todo.copyWith(updatedAt: DateTime.now());
    _replace(optimistic);
    notifyListeners();
    try {
      final updated = await _pocketBaseService.updateTodo(todo.id, {
        'title': todo.title,
        'content': todo.content,
        'status': todo.status.name,
        'priority': todo.priority,
        'sort_order': todo.sortOrder,
        if (todo.dueAt != null)
          'due_at': todo.dueAt!.toUtc().toIso8601String()
        else
          'due_at': '',
      });
      _replace(updated);
      _sortAll();
    } catch (e) {
      _error = e.toString();
      DiagnosticsService.instance
          .warn('todos', 'Could not update todo', error: e);
    }
    notifyListeners();
  }

  Future<void> deleteTodo(String id) async {
    final index = _todos.indexWhere((t) => t.id == id);
    if (index == -1) return;
    final removed = _todos.removeAt(index);
    notifyListeners();
    try {
      await _pocketBaseService.deleteTodo(id);
    } catch (e) {
      _error = e.toString();
      DiagnosticsService.instance.warn('todos', 'Could not delete todo',
          error: e);
      _todos.insert(index, removed); // restore
      notifyListeners();
    }
  }

  /// Persists a manual reorder inside a section. [sectionItems] is the section
  /// list after the UI moved an item; only sort orders that actually change are
  /// written back.
  Future<void> applyReorder(List<TodoItem> sectionItems) async {
    final pending = <Future<TodoItem>>[];
    for (var i = 0; i < sectionItems.length; i++) {
      final item = sectionItems[i];
      final newOrder = i.toDouble();
      if (item.sortOrder == newOrder) continue;
      final optimistic = item.copyWith(sortOrder: newOrder);
      _replace(optimistic);
      pending.add(_pocketBaseService.updateTodo(item.id, {
        'sort_order': newOrder,
      }));
    }
    if (pending.isEmpty) return;
    notifyListeners();
    try {
      await Future.wait(pending);
    } catch (e) {
      _error = e.toString();
      DiagnosticsService.instance.warn('todos', 'Could not persist reorder',
          error: e);
      notifyListeners();
    }
  }

  /// New tasks go on top: one below the smallest existing sort order.
  double _nextTopSortOrder() {
    if (_todos.isEmpty) return 0;
    var min = _todos.first.sortOrder;
    for (final todo in _todos) {
      if (todo.sortOrder < min) min = todo.sortOrder;
    }
    return min - 1;
  }

  void _replace(TodoItem todo) {
    final index = _todos.indexWhere((t) => t.id == todo.id);
    if (index == -1) {
      _todos.add(todo);
    } else {
      _todos[index] = todo;
    }
  }

  void _sortAll() {
    _todos.sort((a, b) {
      final order = a.sortOrder.compareTo(b.sortOrder);
      if (order != 0) return order;
      return a.createdAt.compareTo(b.createdAt);
    });
  }
}
