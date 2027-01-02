import 'package:pocketbase/pocketbase.dart';

/// Progress state of a TODO task.
///
/// Stored as a PocketBase `select` field with exactly these wire names; keep
/// [wireName] in sync with the `values` array in the `todos` migration.
enum TodoStatus {
  open,
  doing,
  done;

  static TodoStatus fromWire(Object? raw) {
    switch (raw) {
      case 'doing':
        return TodoStatus.doing;
      case 'done':
        return TodoStatus.done;
      default:
        return TodoStatus.open;
    }
  }

  /// Next state when the user toggles the checkbox: open → doing → done → open.
  TodoStatus get next {
    switch (this) {
      case TodoStatus.open:
        return TodoStatus.doing;
      case TodoStatus.doing:
        return TodoStatus.done;
      case TodoStatus.done:
        return TodoStatus.open;
    }
  }

  bool get isDone => this == TodoStatus.done;
}

/// Which list section a task belongs to, derived from status + due date.
enum TodoSection { overdue, today, upcoming, someday, done }

/// A single task in the TODO list.
///
/// [content] is a snapshot of the clipboard text taken when the task was
/// created, so the task keeps working after the originating clipboard record
/// is pruned by history_limit / retention_days. [clipId] is only a back
/// pointer and may dangle once that clip is gone.
class TodoItem {
  static const _absent = Object();

  final String id;
  final String title;
  final String content;
  final TodoStatus status;
  final DateTime? dueAt;
  final int priority; // 0 = normal, 1 = high, 2 = urgent
  final double sortOrder;
  final DateTime? doneAt;
  final String? clipId;
  final DateTime createdAt;
  final DateTime updatedAt;

  TodoItem({
    required this.id,
    required this.title,
    this.content = '',
    this.status = TodoStatus.open,
    this.dueAt,
    this.priority = 0,
    this.sortOrder = 0,
    this.doneAt,
    this.clipId,
    required this.createdAt,
    required this.updatedAt,
  });

  factory TodoItem.fromRecord(RecordModel record) {
    DateTime? parse(String key) {
      final raw = record.getStringValue(key, '');
      if (raw.trim().isEmpty) return null;
      return DateTime.tryParse(raw)?.toLocal();
    }

    String? textOrNull(String key) {
      final raw = record.getStringValue(key, '');
      final trimmed = raw.trim();
      return trimmed.isEmpty ? null : trimmed;
    }

    final now = DateTime.now();
    return TodoItem(
      id: record.id,
      title: record.getStringValue('title', ''),
      content: record.getStringValue('content', ''),
      status: TodoStatus.fromWire(record.get('status')),
      dueAt: parse('due_at'),
      priority: (record.get('priority') as num?)?.toInt() ?? 0,
      sortOrder: (record.get('sort_order') as num?)?.toDouble() ?? 0,
      doneAt: parse('done_at'),
      clipId: textOrNull('clip_id'),
      createdAt: DateTime.tryParse(record.getStringValue('created_at', ''))
              ?.toLocal() ??
          now,
      updatedAt: DateTime.tryParse(record.getStringValue('updated_at', ''))
              ?.toLocal() ??
          now,
    );
  }

  /// Section this task belongs to. Done tasks always land in [TodoSection.done]
  /// regardless of their due date.
  TodoSection sectionFor(DateTime now) {
    if (status.isDone) return TodoSection.done;
    final due = dueAt;
    if (due == null) return TodoSection.someday;
    final startOfToday = DateTime(now.year, now.month, now.day);
    final startOfDue = DateTime(due.year, due.month, due.day);
    if (startOfDue.isBefore(startOfToday)) return TodoSection.overdue;
    if (startOfDue == startOfToday) return TodoSection.today;
    return TodoSection.upcoming;
  }

  bool isOverdue(DateTime now) => sectionFor(now) == TodoSection.overdue;

  Map<String, dynamic> toJson() {
    return {
      'title': title,
      'content': content,
      'status': status.name,
      if (dueAt != null) 'due_at': dueAt!.toUtc().toIso8601String(),
      'priority': priority,
      'sort_order': sortOrder,
      if (doneAt != null) 'done_at': doneAt!.toUtc().toIso8601String(),
      if (clipId != null) 'clip_id': clipId,
    };
  }

  /// Shape written into a JSON backup by `ExportImportService`. Distinct from
  /// [toJson] (the PocketBase wire body): a backup carries timestamps and no
  /// relation ids, because the clip a task came from may not be in the file.
  Map<String, dynamic> toExportJson() {
    return {
      'title': title,
      'content': content,
      'status': status.name,
      if (dueAt != null) 'due_at': dueAt!.toUtc().toIso8601String(),
      'priority': priority,
      'sort_order': sortOrder,
      if (doneAt != null) 'done_at': doneAt!.toUtc().toIso8601String(),
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }

  /// Reads a task back from a backup entry. Returns null when the entry has no
  /// usable title, so a corrupt row is skipped instead of creating an empty
  /// task.
  static TodoItem? fromExportJson(Map<String, dynamic> data) {
    final title = (data['title'] as String? ?? '').trim();
    if (title.isEmpty) return null;
    DateTime? date(String key) {
      final raw = data[key];
      if (raw is! String || raw.trim().isEmpty) return null;
      return DateTime.tryParse(raw)?.toLocal();
    }

    final now = DateTime.now();
    return TodoItem(
      id: '',
      title: title,
      content: data['content'] as String? ?? '',
      status: TodoStatus.fromWire(data['status']),
      dueAt: date('due_at'),
      priority: (data['priority'] as num?)?.toInt() ?? 0,
      sortOrder: (data['sort_order'] as num?)?.toDouble() ?? 0,
      doneAt: date('done_at'),
      createdAt: date('created_at') ?? now,
      updatedAt: date('updated_at') ?? now,
    );
  }

  /// Builds the initial title for a task created from clipboard text: first
  /// non-empty line, trimmed to a readable length.
  static String titleFromContent(String content) {
    for (final line in content.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      return trimmed.length > 80 ? '${trimmed.substring(0, 80)}…' : trimmed;
    }
    return '';
  }

  TodoItem copyWith({
    String? id,
    String? title,
    String? content,
    TodoStatus? status,
    Object? dueAt = _absent,
    int? priority,
    double? sortOrder,
    Object? doneAt = _absent,
    Object? clipId = _absent,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return TodoItem(
      id: id ?? this.id,
      title: title ?? this.title,
      content: content ?? this.content,
      status: status ?? this.status,
      dueAt: identical(dueAt, _absent) ? this.dueAt : dueAt as DateTime?,
      priority: priority ?? this.priority,
      sortOrder: sortOrder ?? this.sortOrder,
      doneAt: identical(doneAt, _absent) ? this.doneAt : doneAt as DateTime?,
      clipId: identical(clipId, _absent) ? this.clipId : clipId as String?,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
