import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/models/todo_item.dart';

void main() {
  final now = DateTime(2026, 3, 10, 15, 30);

  TodoItem task({
    String id = 't1',
    String title = 'T',
    String content = '',
    TodoStatus status = TodoStatus.open,
    DateTime? dueAt,
    int priority = 0,
    double sortOrder = 0,
  }) {
    return TodoItem(
      id: id,
      title: title,
      content: content,
      status: status,
      dueAt: dueAt,
      priority: priority,
      sortOrder: sortOrder,
      createdAt: now,
      updatedAt: now,
    );
  }

  group('TodoStatus', () {
    test('fromWire maps known values and defaults unknown to open', () {
      expect(TodoStatus.fromWire('open'), TodoStatus.open);
      expect(TodoStatus.fromWire('doing'), TodoStatus.doing);
      expect(TodoStatus.fromWire('done'), TodoStatus.done);
      expect(TodoStatus.fromWire(null), TodoStatus.open);
      expect(TodoStatus.fromWire('garbage'), TodoStatus.open);
    });

    test('next cycles open → doing → done → open', () {
      expect(TodoStatus.open.next, TodoStatus.doing);
      expect(TodoStatus.doing.next, TodoStatus.done);
      expect(TodoStatus.done.next, TodoStatus.open);
    });
  });

  group('TodoItem.sectionFor', () {
    test('done tasks always land in the done section', () {
      final overdueDone = task(
        status: TodoStatus.done,
        dueAt: now.subtract(const Duration(days: 5)),
      );
      expect(overdueDone.sectionFor(now), TodoSection.done);
    });

    test('past due date is overdue', () {
      final t = task(dueAt: now.subtract(const Duration(days: 1)));
      expect(t.sectionFor(now), TodoSection.overdue);
      expect(t.isOverdue(now), isTrue);
    });

    test('same calendar day counts as today regardless of hour', () {
      final earlierToday = task(dueAt: DateTime(2026, 3, 10, 1, 0));
      final laterToday = task(dueAt: DateTime(2026, 3, 10, 23, 0));
      expect(earlierToday.sectionFor(now), TodoSection.today);
      expect(laterToday.sectionFor(now), TodoSection.today);
    });

    test('future date is upcoming and no date is someday', () {
      expect(
        task(dueAt: DateTime(2026, 3, 12)).sectionFor(now),
        TodoSection.upcoming,
      );
      expect(task().sectionFor(now), TodoSection.someday);
    });

    test('doing tasks keep their due-date section', () {
      final t = task(
        status: TodoStatus.doing,
        dueAt: DateTime(2026, 3, 12),
      );
      expect(t.sectionFor(now), TodoSection.upcoming);
    });
  });

  group('TodoItem.titleFromContent', () {
    test('takes the first non-empty line', () {
      expect(
        TodoItem.titleFromContent('\n\n  fix the build  \nmore detail'),
        'fix the build',
      );
    });

    test('truncates long single lines with an ellipsis', () {
      final long = 'x' * 200;
      final title = TodoItem.titleFromContent(long);
      expect(title.length, 81); // 80 chars + ellipsis
      expect(title.endsWith('…'), isTrue);
    });

    test('blank content yields an empty title', () {
      expect(TodoItem.titleFromContent('   \n\t\n'), '');
    });
  });

  group('TodoItem.copyWith', () {
    test('clears dueAt and clipId when null is passed explicitly', () {
      final t = task(dueAt: DateTime(2026, 3, 12)).copyWith(clipId: 'clip_1');
      final cleared = t.copyWith(dueAt: null, clipId: null);
      expect(cleared.dueAt, isNull);
      expect(cleared.clipId, isNull);
    });

    test('omitting dueAt preserves the existing value', () {
      final t = task(dueAt: DateTime(2026, 3, 12));
      final updated = t.copyWith(title: 'renamed');
      expect(updated.title, 'renamed');
      expect(updated.dueAt, isNotNull);
    });

    test('status change to done can carry doneAt', () {
      final t = task();
      final done = t.copyWith(status: TodoStatus.done, doneAt: now);
      expect(done.status, TodoStatus.done);
      expect(done.doneAt, now);
    });
  });

  group('TodoItem.toJson', () {
    test('emits status wire name and omits null optional fields', () {
      final t = task(status: TodoStatus.doing);
      final json = t.toJson();
      expect(json['status'], 'doing');
      expect(json.containsKey('due_at'), isFalse);
      expect(json.containsKey('done_at'), isFalse);
      expect(json.containsKey('clip_id'), isFalse);
    });

    test('includes due_at and clip_id when set', () {
      final t = task(dueAt: DateTime.utc(2026, 3, 12)).copyWith(clipId: 'c1');
      final json = t.toJson();
      expect(json['due_at'], '2026-03-12T00:00:00.000Z');
      expect(json['clip_id'], 'c1');
    });
  });
}
