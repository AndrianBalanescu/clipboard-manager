import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/clipboard_item.dart';
import '../models/url_metadata.dart';
import '../utils/content_type_detector.dart';
import 'diagnostics_service.dart';
import 'pocketbase_service.dart';

/// Proactive URL metadata extraction and caching service.
/// Fetches logos/favicons, page titles, descriptions, and OpenGraph preview images.
class UrlMetadataService extends ChangeNotifier {
  static final UrlMetadataService instance = UrlMetadataService._();

  UrlMetadataService._();

  // In-memory cache: normalized URL -> UrlMetadata
  final Map<String, UrlMetadata> _cache = {};

  // Deduplication of in-flight fetches
  final Map<String, Future<UrlMetadata?>> _inFlight = {};

  /// Check if metadata for [url] is already cached in memory
  UrlMetadata? getCached(String url) {
    final normalized = normalizeUrl(url);
    return _cache[normalized];
  }

  /// Normalize URL for consistent lookup and fetching
  static String normalizeUrl(String raw) {
    var trimmed = raw.trim();
    if (trimmed.startsWith('www.')) {
      trimmed = 'https://$trimmed';
    }
    return trimmed;
  }

  /// Extract host domain from URL string
  static String extractDomain(String url) {
    try {
      final normalized = normalizeUrl(url);
      final uri = Uri.parse(normalized);
      final host = uri.host.trim();
      return host.isNotEmpty ? host : normalized;
    } catch (_) {
      return url;
    }
  }

  /// Check if a host is publicly fetchable (not localhost, private IP, or local hostname)
  static bool _isPublicHost(String host) {
    final lowerHost = host.toLowerCase();
    if (lowerHost == 'localhost' ||
        lowerHost == '127.0.0.1' ||
        lowerHost == '0.0.0.0' ||
        lowerHost == '::1' ||
        lowerHost == '[::1]') {
      return false;
    }
    // Private IP ranges
    if (lowerHost.startsWith('10.') ||
        lowerHost.startsWith('192.168.') ||
        lowerHost.startsWith('169.254.') ||
        lowerHost.startsWith('172.16.') ||
        lowerHost.startsWith('172.17.') ||
        lowerHost.startsWith('172.18.') ||
        lowerHost.startsWith('172.19.') ||
        lowerHost.startsWith('172.2') ||
        lowerHost.startsWith('172.30.') ||
        lowerHost.startsWith('172.31.')) {
      return false;
    }
    // Local hostnames (no dot = local hostname like 'homelab')
    if (!lowerHost.contains('.')) {
      return false;
    }
    return true;
  }

  /// Build reliable high-res favicon URLs for a given host / URL
  static List<String> buildFaviconCandidates(String url) {
    final domain = extractDomain(url);
    final cleanDomain = domain.toLowerCase().startsWith('www.')
        ? domain.substring(4)
        : domain;

    // For local/private hosts, only use direct /favicon.ico or empty list
    if (!_isPublicHost(domain)) {
      return [
        'http://$domain/favicon.ico',
      ];
    }

    return [
      // Google S2 Favicon API (supports high-res 128px PNG, fast and handles transparent logos)
      'https://t0.gstatic.com/faviconV2?client=SOCIAL&type=FAVICON&fallback_opts=TYPE,SIZE,URL&url=${Uri.encodeComponent(url)}&size=128',
      // DuckDuckGo Favicon Service
      'https://icons.duckduckgo.com/ip3/$cleanDomain.ico',
      // Direct /favicon.ico fallback
      'https://$domain/favicon.ico',
    ];
  }

  /// Prefetch metadata for [rawUrl].
  /// If [recordId] and [pbService] are provided, the extracted metadata is
  /// automatically persisted into PocketBase so subsequent app runs load it instantly.
  Future<UrlMetadata?> prefetch(
    String rawUrl, {
    String? recordId,
    PocketBaseService? pbService,
  }) async {
    final url = normalizeUrl(rawUrl);
    if (!_isValidUrl(url)) return null;

    // Return from in-memory cache if available
    if (_cache.containsKey(url)) {
      return _cache[url];
    }

    // Reuse in-flight request if one is already pending
    if (_inFlight.containsKey(url)) {
      return await _inFlight[url];
    }

    final completer = Completer<UrlMetadata?>();
    _inFlight[url] = completer.future;

    try {
      final metadata = await _fetchFromNetwork(url);
      if (metadata != null) {
        _cache[url] = metadata;

        // Persist to PocketBase in background if requested
        if (recordId != null && pbService != null) {
          unawaited(_saveToPocketBase(recordId, metadata, pbService));
        }

        notifyListeners();
      }
      completer.complete(metadata);
      return metadata;
    } catch (e) {
      // Create a fallback metadata with favicon and domain so the card still looks good
      final fallback = _buildFallbackMetadata(url);
      _cache[url] = fallback;
      notifyListeners();
      completer.complete(fallback);
      return fallback;
    } finally {
      _inFlight.remove(url);
    }
  }

  /// Populate the cache from an already-loaded ClipboardItem
  void seedFromItem(ClipboardItem item) {
    if (item.urlMetadata != null) {
      final url = normalizeUrl(item.displayContent);
      _cache[url] = item.urlMetadata!;
    }
  }

  /// Batch prefetch URL items in the background with bounded concurrency
  void prefetchBatch(List<ClipboardItem> items, PocketBaseService pbService,
      {bool enabled = true}) {
    if (!enabled) return;
    final urlItems = items.where((item) {
      final text = item.displayContent.trim();
      return ContentTypeDetector.detect(text) == ContentType.url &&
          item.urlMetadata == null &&
          !_cache.containsKey(normalizeUrl(text)) &&
          !_inFlight.containsKey(normalizeUrl(text));
    }).toList();

    if (urlItems.isEmpty) return;

    // Process in background with a concurrency limit of 3
    unawaited(() async {
      const concurrency = 3;
      for (var i = 0; i < urlItems.length; i += concurrency) {
        final chunk = urlItems.skip(i).take(concurrency);
        await Future.wait(chunk.map((item) => prefetch(
              item.displayContent,
              recordId: item.id,
              pbService: pbService,
            )));
        // Brief pause between chunks to be polite to the network
        await Future.delayed(const Duration(milliseconds: 150));
      }
    }());
  }

  Future<UrlMetadata?> _fetchFromNetwork(String url) async {
    final uri = Uri.parse(url);
    final defaultFavicons = buildFaviconCandidates(url);

    try {
      final response = await DiagnosticsService.instance.trackRequest(
        'GET',
        uri,
        note: 'URL metadata prefetch',
        timeout: const Duration(seconds: 4),
        send: () => http.get(
          uri,
          headers: {
            'User-Agent':
                'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36',
            'Accept':
                'text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,*/*;q=0.8',
            'Accept-Language': 'en-US,en;q=0.9',
            'Sec-Fetch-Dest': 'document',
            'Sec-Fetch-Mode': 'navigate',
          },
        ),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        // Read up to 200KB of the response body to avoid parsing gigantic HTML files
        String body = response.body;
        if (body.length > 200000) {
          body = body.substring(0, 200000);
        }
        return _parseHtml(url, uri, body, defaultFavicons.first);
      }
    } catch (_) {
      // Network fetch error or timeout, will fall back
    }

    return _buildFallbackMetadata(url);
  }

  UrlMetadata _parseHtml(
    String originalUrl,
    Uri uri,
    String html,
    String defaultFavicon,
  ) {
    String? title;
    String? description;
    String? imageUrl;
    String? siteName;
    String? htmlFavicon;

    // 1. Title: og:title -> twitter:title -> <title>
    title = _extractMetaTag(html, 'og:title') ??
        _extractMetaTag(html, 'twitter:title') ??
        _extractTag(html, 'title');

    // 2. Description: og:description -> twitter:description -> description
    description = _extractMetaTag(html, 'og:description') ??
        _extractMetaTag(html, 'twitter:description') ??
        _extractMetaTag(html, 'description');

    // 3. Image: og:image -> twitter:image
    imageUrl = _extractMetaTag(html, 'og:image') ??
        _extractMetaTag(html, 'twitter:image') ??
        _extractMetaTag(html, 'twitter:image:src');

    // 4. Site Name: og:site_name
    siteName = _extractMetaTag(html, 'og:site_name');

    // 5. Favicon from HTML: apple-touch-icon -> icon -> shortcut icon
    htmlFavicon = _extractLinkRel(html, 'apple-touch-icon') ??
        _extractLinkRel(html, 'icon') ??
        _extractLinkRel(html, 'shortcut icon');

    // Clean & decode HTML entities
    title = _decodeHtmlEntities(title);
    description = _decodeHtmlEntities(description);
    siteName = _decodeHtmlEntities(siteName);

    // Resolve relative image URL
    if (imageUrl != null && imageUrl.isNotEmpty) {
      try {
        imageUrl = uri.resolve(imageUrl).toString();
      } catch (_) {}
      if (imageUrl!.toLowerCase().split('?').first.endsWith('.svg')) {
        imageUrl = null; // Flutter's Image.network does not support SVG
      }
    }

    // Resolve relative favicon URL
    String faviconUrl = defaultFavicon;
    if (htmlFavicon != null && htmlFavicon.isNotEmpty) {
      try {
        final resolved = uri.resolve(htmlFavicon).toString();
        // SVG favicons cause Flutter's Image.network to throw an assertion
        if (!resolved.toLowerCase().split('?').first.endsWith('.svg')) {
          faviconUrl = resolved;
        }
      } catch (_) {}
    }

    // Final fallback for title
    final cleanTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : _cleanFallbackTitle(uri);

    return UrlMetadata(
      originalUrl: originalUrl,
      title: cleanTitle,
      description: description?.trim(),
      imageUrl: imageUrl,
      domain: uri.host,
      faviconUrl: faviconUrl,
      siteName: siteName?.trim(),
    );
  }

  UrlMetadata _buildFallbackMetadata(String url) {
    final domain = extractDomain(url);
    final favicons = buildFaviconCandidates(url);
    Uri? uri;
    try {
      uri = Uri.parse(url);
    } catch (_) {}

    return UrlMetadata(
      originalUrl: url,
      title: uri != null ? _cleanFallbackTitle(uri) : domain,
      description: null,
      imageUrl: null,
      domain: domain,
      faviconUrl: favicons.first,
      siteName: null,
    );
  }

  static String _cleanFallbackTitle(Uri uri) {
    if (uri.path.isEmpty || uri.path == '/') {
      return uri.host;
    }
    // E.g. /flutter/flutter -> flutter / flutter
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isNotEmpty) {
      return segments.join(' / ');
    }
    return uri.host;
  }

  static String? _extractMetaTag(String html, String propertyName) {
    final patterns = [
      RegExp('<meta[^>]*property=["\']$propertyName["\'][^>]*content=["\']([^"\']+)["\']',
          caseSensitive: false),
      RegExp('<meta[^>]*content=["\']([^"\']+)["\'][^>]*property=["\']$propertyName["\']',
          caseSensitive: false),
      RegExp('<meta[^>]*name=["\']$propertyName["\'][^>]*content=["\']([^"\']+)["\']',
          caseSensitive: false),
      RegExp('<meta[^>]*content=["\']([^"\']+)["\'][^>]*name=["\']$propertyName["\']',
          caseSensitive: false),
    ];

    for (final pattern in patterns) {
      final match = pattern.firstMatch(html);
      if (match != null && match.group(1) != null) {
        final val = match.group(1)!.trim();
        if (val.isNotEmpty) return val;
      }
    }
    return null;
  }

  static String? _extractTag(String html, String tagName) {
    final pattern = RegExp('<$tagName[^>]*>(.*?)</$tagName>',
        caseSensitive: false, dotAll: true);
    final match = pattern.firstMatch(html);
    if (match != null && match.group(1) != null) {
      final val = match.group(1)!.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (val.isNotEmpty) return val;
    }
    return null;
  }

  static String? _extractLinkRel(String html, String relValue) {
    final patterns = [
      RegExp('<link[^>]*rel=["\'][^"\']*$relValue[^"\']*["\'][^>]*href=["\']([^"\']+)["\']',
          caseSensitive: false),
      RegExp('<link[^>]*href=["\']([^"\']+)["\'][^>]*rel=["\'][^"\']*$relValue[^"\']*["\']',
          caseSensitive: false),
    ];

    for (final pattern in patterns) {
      final match = pattern.firstMatch(html);
      if (match != null && match.group(1) != null) {
        final val = match.group(1)!.trim();
        if (val.isNotEmpty) return val;
      }
    }
    return null;
  }

  static String? _decodeHtmlEntities(String? text) {
    if (text == null) return null;
    return text
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&#x27;', "'")
        .replaceAll('&#x2F;', '/')
        .replaceAll('&mdash;', '—')
        .replaceAll('&ndash;', '–')
        .replaceAll('&hellip;', '…')
        .replaceAll('&nbsp;', ' ')
        .replaceAllMapped(RegExp(r'&#(\d+);'), (match) {
          try {
            final code = int.parse(match.group(1)!);
            return String.fromCharCode(code);
          } catch (_) {
            return match.group(0)!;
          }
        });
  }

  static bool _isValidUrl(String url) {
    try {
      final uri = Uri.parse(url);
      return uri.hasScheme && (uri.scheme == 'http' || uri.scheme == 'https');
    } catch (_) {
      return false;
    }
  }

  Future<void> _saveToPocketBase(
    String recordId,
    UrlMetadata metadata,
    PocketBaseService pbService,
  ) async {
    try {
      // Read current record to merge json field
      final record = await pbService.getClipboardItem(recordId);
      final currentJson = Map<String, dynamic>.from(record.json ?? {});
      currentJson['url_metadata'] = metadata.toJson();

      await pbService.updateClipboardItem(recordId, {
        'json': currentJson,
      });
    } catch (e) {
      // Non-critical persistence failure; cached in memory already
      if (kDebugMode) {
        print('UrlMetadataService: Could not persist metadata to PB: $e');
      }
    }
  }
}
