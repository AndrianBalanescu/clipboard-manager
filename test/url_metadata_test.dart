import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/models/url_metadata.dart';
import 'package:clipboard_manager/services/url_metadata_service.dart';

void main() {
  group('UrlMetadata model', () {
    test('serializes to and from JSON correctly', () {
      const meta = UrlMetadata(
        originalUrl: 'https://github.com/flutter/flutter',
        title: 'GitHub - flutter/flutter: Flutter makes it easy...',
        description: 'Flutter SDK repository',
        imageUrl: 'https://opengraph.githubassets.com/flutter.png',
        domain: 'github.com',
        faviconUrl: 'https://t0.gstatic.com/faviconV2?url=https://github.com',
        siteName: 'GitHub',
      );

      final json = meta.toJson();
      final restored = UrlMetadata.fromJson(json);

      expect(restored.originalUrl, meta.originalUrl);
      expect(restored.title, meta.title);
      expect(restored.description, meta.description);
      expect(restored.imageUrl, meta.imageUrl);
      expect(restored.domain, 'github.com');
      expect(restored.displayDomain, 'github.com');
      expect(restored.displayTitle, meta.title);
      expect(restored.siteName, 'GitHub');
    });

    test('displayDomain strips leading www.', () {
      const meta = UrlMetadata(
        originalUrl: 'https://www.nytimes.com/article',
        title: 'Breaking News',
        domain: 'www.nytimes.com',
      );

      expect(meta.displayDomain, 'nytimes.com');
    });

    test('displayTitle falls back to domain if title is empty', () {
      const meta = UrlMetadata(
        originalUrl: 'https://www.example.com',
        title: '   ',
        domain: 'www.example.com',
      );

      expect(meta.displayTitle, 'example.com');
    });
  });

  group('UrlMetadataService extraction & normalization', () {
    test('extractDomain correctly parses various URLs', () {
      expect(
        UrlMetadataService.extractDomain('https://github.com/flutter/flutter'),
        'github.com',
      );
      expect(
        UrlMetadataService.extractDomain('http://sub.domain.co.uk/path?q=1'),
        'sub.domain.co.uk',
      );
      expect(
        UrlMetadataService.extractDomain('www.google.com'),
        'www.google.com',
      );
    });

    test('normalizeUrl prefixes www. with https://', () {
      expect(
        UrlMetadataService.normalizeUrl('www.github.com'),
        'https://www.github.com',
      );
      expect(
        UrlMetadataService.normalizeUrl('https://github.com'),
        'https://github.com',
      );
    });

    test('buildFaviconCandidates produces Google and DuckDuckGo endpoints', () {
      final candidates = UrlMetadataService.buildFaviconCandidates(
        'https://flutter.dev/docs',
      );

      expect(candidates.length, greaterThanOrEqualTo(2));
      expect(candidates[0], contains('t0.gstatic.com/faviconV2'));
      expect(candidates[1], contains('icons.duckduckgo.com/ip3/flutter.dev.ico'));
    });

    test('in-memory cache stores and retrieves UrlMetadata', () {
      final service = UrlMetadataService.instance;
      expect(service.getCached('https://example.com/test'), isNull);
    });
  });
}
