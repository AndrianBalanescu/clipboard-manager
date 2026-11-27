import 'package:test/test.dart';
import 'package:clipboard_manager/services/quick_action_service.dart';

void main() {
  group('QuickActionService Tests', () {
    final service = QuickActionService.instance;

    test('Strips UTM and tracking params from URLs', () {
      const dirtyUrl = 'https://example.com/product?id=123&utm_source=twitter&utm_medium=social&fbclid=IwAR123';
      final result = service.stripUrlTracking(dirtyUrl);
      expect(result.transformedText, equals('https://example.com/product?id=123'));
      expect(result.description, contains('Removed 3 tracking parameter(s)'));
    });

    test('Leaves clean URLs untouched', () {
      const cleanUrl = 'https://flutter.dev/docs?page=1';
      final result = service.stripUrlTracking(cleanUrl);
      expect(result.transformedText, equals(cleanUrl));
      expect(result.description, equals('No tracking parameters found'));
    });

    test('Prettifies compact JSON with 2-space indentation', () {
      const compactJson = '{"name":"ClipboardApp","version":1}';
      final result = service.prettifyJson(compactJson);
      expect(result.transformedText, contains('\n  "name": "ClipboardApp",'));
    });

    test('Minifies formatted JSON to a single line', () {
      const formattedJson = '''{\n  "name": "ClipboardApp",\n  "version": 1\n}''';
      final result = service.minifyJson(formattedJson);
      expect(result.transformedText, equals('{"name":"ClipboardApp","version":1}'));
    });

    test('Escapes strings for source code insertion', () {
      const rawText = 'Line 1\nLine 2 with "quotes" and \\backslashes\\';
      final result = service.escapeForStringLiteral(rawText);
      expect(result.transformedText, equals(r'"Line 1\nLine 2 with \"quotes\" and \\backslashes\\"'));
    });
  });
}
