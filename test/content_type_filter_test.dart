import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:flutter_test/flutter_test.dart';

ClipboardItem _item({
  String? text,
  String? file,
  Map<String, dynamic>? json,
  String? content,
}) {
  final now = DateTime.utc(2026, 9, 17, 12);
  return ClipboardItem(
    id: 'id_${text ?? file ?? content ?? 'json'}',
    text: text,
    content: content,
    file: file,
    json: json,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  group('content type filters', () {
    final image = _item(file: 'screenshot_1.png');
    final text = _item(text: 'hello world');
    final jsonItem = _item(json: {'a': 1});
    final code = _item(text: 'function test() { return 1; }');
    final url = _item(text: 'https://example.com/page');

    test('images filter only matches items with a stored file', () {
      expect(matchesContentTypeFilter(image, ContentTypeFilter.images), isTrue);
      expect(matchesContentTypeFilter(text, ContentTypeFilter.images), isFalse);
      expect(matchesContentTypeFilter(url, ContentTypeFilter.images), isFalse);
    });

    test('text filter excludes images and json', () {
      expect(matchesContentTypeFilter(text, ContentTypeFilter.text), isTrue);
      expect(matchesContentTypeFilter(url, ContentTypeFilter.text), isTrue);
      expect(matchesContentTypeFilter(image, ContentTypeFilter.text), isFalse);
      expect(
        matchesContentTypeFilter(jsonItem, ContentTypeFilter.text),
        isFalse,
      );
    });

    test('json filter matches stored json content', () {
      expect(
          matchesContentTypeFilter(jsonItem, ContentTypeFilter.json), isTrue);
      expect(matchesContentTypeFilter(text, ContentTypeFilter.json), isFalse);
    });

    test('code and url filters use content heuristics', () {
      expect(matchesContentTypeFilter(code, ContentTypeFilter.code), isTrue);
      expect(matchesContentTypeFilter(url, ContentTypeFilter.code), isFalse);
      expect(matchesContentTypeFilter(url, ContentTypeFilter.urls), isTrue);
      expect(matchesContentTypeFilter(code, ContentTypeFilter.urls), isFalse);
    });

    test('all filter is permissive', () {
      for (final item in [image, text, jsonItem, code, url]) {
        expect(matchesContentTypeFilter(item, ContentTypeFilter.all), isTrue);
      }
    });

    test('an image item is never reported as empty text', () {
      final rendered = [
        image,
        text,
        jsonItem,
      ].where((i) => matchesContentTypeFilter(i, ContentTypeFilter.images));

      expect(rendered, hasLength(1));
      expect(rendered.single.file, 'screenshot_1.png');
    });
  });
}
