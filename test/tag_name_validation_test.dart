import 'package:clipboard_manager/models/tag.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:flutter_test/flutter_test.dart';

Tag tag(String name) => Tag(
      id: name,
      name: name,
      color: '#3B82F6',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      userId: '',
    );

void main() {
  group('isDuplicateTagName', () {
    final tags = [tag('Work'), tag('Personal')];

    test('matches names case-insensitively after trimming', () {
      expect(isDuplicateTagName(tags, ' work '), isTrue);
      expect(isDuplicateTagName(tags, 'PERSONAL'), isTrue);
    });

    test('allows a distinct non-empty name', () {
      expect(isDuplicateTagName(tags, 'Reading'), isFalse);
    });

    test('does not treat blank input as a duplicate', () {
      expect(isDuplicateTagName(tags, '   '), isFalse);
    });
  });
}
