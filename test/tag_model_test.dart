import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/models/tag.dart';

void main() {
  final now = DateTime(2025, 1, 1, 12, 0, 0);

  Tag makeTag({
    String id = '1',
    String name = 'work',
    String color = '#FF5722',
    String userId = 'user1',
  }) {
    return Tag(
      id: id,
      name: name,
      color: color,
      createdAt: now,
      updatedAt: now,
      userId: userId,
    );
  }

  group('Tag', () {
    test('constructor stores all fields', () {
      final tag = makeTag();
      expect(tag.id, '1');
      expect(tag.name, 'work');
      expect(tag.color, '#FF5722');
      expect(tag.userId, 'user1');
      expect(tag.createdAt, now);
      expect(tag.updatedAt, now);
    });

    test('copyWith updates only specified fields', () {
      final tag = makeTag();
      final updated = tag.copyWith(name: 'personal', color: '#4CAF50');
      expect(updated.name, 'personal');
      expect(updated.color, '#4CAF50');
      expect(updated.id, '1');
      expect(updated.userId, 'user1');
    });

    test('copyWith preserves unspecified fields', () {
      final tag = makeTag(name: 'urgent', color: '#F44336');
      final updated = tag.copyWith(userId: 'user2');
      expect(updated.name, 'urgent');
      expect(updated.color, '#F44336');
    });

    test('toJson serializes name and color only', () {
      final tag = makeTag(name: 'ideas', color: '#9C27B0');
      final json = tag.toJson();
      expect(json, {'name': 'ideas', 'color': '#9C27B0'});
      expect(json.length, 2);
    });
  });
}