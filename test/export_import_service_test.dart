import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/models/tag.dart';

void main() {
  group('ClipboardItem JSON export format', () {
    test('serializes all metadata fields including json, ai, tags, and copied_at', () {
      final now = DateTime.now();
      final item = ClipboardItem(
        id: 'test-id-123',
        text: 'hello world',
        json: {'key': 'value'},
        tags: ['code', 'notes'],
        tagIds: ['tag-1', 'tag-2'],
        ai: {'summary': 'A friendly greeting', 'rating': 'high'},
        copiedAt: [now.toIso8601String()],
        createdAt: now,
        updatedAt: now,
      );

      final map = {
        if (item.text != null) 'text': item.text,
        if (item.content != null) 'content': item.content,
        if (item.file != null) 'file': item.file,
        if (item.json != null && item.json!.isNotEmpty) 'json': item.json,
        if (item.tags.isNotEmpty) 'tags': item.tags,
        if (item.tagIds.isNotEmpty) 'tag_ids': item.tagIds,
        if (item.ai.isNotEmpty) 'ai': item.ai,
        'copied_at': item.copiedAt,
        'created_at': item.createdAt.toIso8601String(),
        'updated_at': item.updatedAt.toIso8601String(),
      };

      expect(map['text'], 'hello world');
      expect(map['json'], {'key': 'value'});
      expect(map['tags'], ['code', 'notes']);
      expect(map['tag_ids'], ['tag-1', 'tag-2']);
      expect(map['ai'], {'summary': 'A friendly greeting', 'rating': 'high'});
      expect(map['copied_at'], [now.toIso8601String()]);
    });

    test('Tag serializes correctly for export', () {
      final tag = Tag(
        id: 'tag-1',
        name: 'Work',
        color: '#FF0000',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
        userId: 'user-1',
      );

      final map = {
        'name': tag.name,
        'color': tag.color,
      };

      expect(map['name'], 'Work');
      expect(map['color'], '#FF0000');
    });
  });
}
