import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/models/snippet.dart';

void main() {
  group('Snippet', () {
    test('copyWith updates only specified fields', () {
      final s = Snippet(
        id: '1',
        title: 'Greeting',
        content: 'Hello, World!',
        category: 'Personal',
        shortcut: 'hi',
      );
      final updated = s.copyWith(title: 'Welcome');
      expect(updated.id, '1');
      expect(updated.title, 'Welcome');
      expect(updated.content, 'Hello, World!');
      expect(updated.category, 'Personal');
      expect(updated.shortcut, 'hi');
    });

    test('copyWith can clear shortcut with null', () {
      final s = Snippet(
        id: '1',
        title: 'T',
        content: 'C',
        shortcut: 'abc',
      );
      final updated = s.copyWith(shortcut: null);
      expect(updated.shortcut, isNull);
    });

    test('defaults category to General', () {
      final s = Snippet(id: '1', title: 'T', content: 'C');
      expect(s.category, 'General');
      expect(s.shortcut, isNull);
    });
  });
}