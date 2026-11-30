import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:super_clipboard/super_clipboard.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'diagnostics_service.dart';
import 'pocketbase_service.dart';
import 'url_metadata_service.dart';
import 'jev_triage_service.dart';
import 'project_context_service.dart';
import '../utils/content_type_detector.dart';
import '../utils/recent_content_ring.dart';

/// Native pasteboard channel. macOS exposes NSPasteboard.changeCount which
/// increments on every clipboard write. Polling that count is ~free; without
/// it we re-read (and MD5) full clipboard payloads every tick, e.g. a 97KB
/// screenshot each second.
class _PasteboardChannel {
  static const MethodChannel _channel =
      MethodChannel('clipboard_app/pasteboard');

  /// Returns the system pasteboard change count, or null when the native
  /// implementation is unavailable (non-macOS platforms).
  static Future<int?> getChangeCount() async {
    try {
      final count = await _channel.invokeMethod<int>('getChangeCount');
      return count;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Returns the name of the frontmost application, or null when the native
  /// implementation is unavailable (non-macOS platforms).
  static Future<String?> getSourceApp() async {
    try {
      final name = await _channel.invokeMethod<String>('getSourceApp');
      return name;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Returns newline-joined file:// URLs when the pasteboard holds copied
  /// files (Finder/Explorer multi-copy), or null when none are present.
  static Future<String?> getFilePaths() async {
    try {
      return await _channel.invokeMethod<String>('getFilePaths');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

class ClipboardService {
  final PocketBaseService _pocketBaseService;
  Timer? _timer;
  String _lastClipboardContent = '';
  String _lastImageHash = '';
  String _lastTextHash = '';
  bool _isMonitoring = false;
  bool _isProcessingClipboard = false;
  int? _lastChangeCount;
  final Map<String, DateTime> _recentlyDeleted =
      {}; // normalized content -> timestamp

  /// Bounded ring of recently-seen normalized text content. Prevents the
  /// A → B → A re-save duplicate that a single "most recent DB item" check
  /// cannot catch (Maccy #1445 — same content copied multiple times creates
  /// duplicate entries).
  final RecentContentRing _recentText;

  /// Bounded ring of recently-seen image hashes. Same idea as
  /// [_recentText] but for images — [_lastImageHash] alone only compares
  /// against the immediately preceding image, so img1 → img2 → img1 would
  /// re-save img1.
  final RecentContentRing _recentImages;

  /// Active workspace group ID. When set, all new clipboard items are
  /// auto-assigned to this group so clipboard history is isolated per
  /// workspace/project (NP6).
  String? _activeGroupId;

  /// Whether to prefetch URL metadata on copy.
  bool prefetchUrlMetadata = true;

  // Cached S1 Triage Settings (in-memory cache to keep copy hot-path zero DB overhead)
  bool _cachedS1Enabled = false;
  String? _cachedS1Endpoint;
  String? _cachedS1Model;
  String? _cachedS1ApiKey;
  DateTime? _lastS1SettingsFetch;
  static const Duration _s1SettingsCacheTtl = Duration(seconds: 30);

  /// Allows SettingsProvider or ViewProvider to invalidate or update the cached S1 settings directly
  void updateCachedS1Settings({
    required bool enabled,
    String? endpoint,
    String? model,
    String? apiKey,
  }) {
    _cachedS1Enabled = enabled;
    _cachedS1Endpoint = endpoint;
    _cachedS1Model = model;
    _cachedS1ApiKey = apiKey;
    _lastS1SettingsFetch = DateTime.now();
  }

  ClipboardService(this._pocketBaseService,
      {int recentTextCapacity = 64, int recentImageCapacity = 32})
      : _recentText = RecentContentRing(recentTextCapacity),
        _recentImages = RecentContentRing(recentImageCapacity);

  String get lastClipboardContent => _lastClipboardContent;
  String? get activeGroupId => _activeGroupId;

  /// Set the active workspace. Pass null to disable isolation (all items
  /// go to the default ungrouped pool).
  void setActiveGroupId(String? groupId) {
    _activeGroupId = groupId;
  }

  // Normalize text for duplicate/deleted checks
  String _normalize(String input) => RecentContentRing.normalize(input);

  void markContentDeleted(String content,
      {Duration ttl = const Duration(seconds: 60)}) {
    final norm = _normalize(content);
    if (norm.isEmpty) return;
    _recentlyDeleted[norm] = DateTime.now().add(ttl);
  }

  bool _isRecentlyDeleted(String content) {
    final norm = _normalize(content);
    if (norm.isEmpty) return false;
    // Clean expired
    final now = DateTime.now();
    _recentlyDeleted.removeWhere((_, expires) => expires.isBefore(now));
    final expires = _recentlyDeleted[norm];
    return expires != null && expires.isAfter(now);
  }

  void startMonitoring({Duration interval = const Duration(seconds: 1)}) {
    if (_isMonitoring) return;

    _isMonitoring = true;
    _timer = Timer.periodic(interval, (_) => _checkClipboard());
  }

  void stopMonitoring() {
    _timer?.cancel();
    _timer = null;
    _isMonitoring = false;
  }

  Future<void> _checkClipboard() async {
    if (_isProcessingClipboard) return;
    _isProcessingClipboard = true;
    int? observedChangeCount;
    try {
      // Cheap change-detection: skip the full read (and the per-second
      // image decode + MD5) unless the pasteboard actually changed.
      final changeCount = await _PasteboardChannel.getChangeCount();
      if (changeCount != null) {
        if (_lastChangeCount != null && changeCount == _lastChangeCount) {
          return;
        }
        observedChangeCount = changeCount;
      }
      // No native changeCount (Linux/Windows): fall through and let the
      // content-hash comparison below decide whether anything changed.

      final clipboard = SystemClipboard.instance;
      if (clipboard == null) {
        // Clipboard API not supported, fall back to basic
        await _checkBasicClipboard();
        return;
      }

      final reader = await clipboard.read();

      // File copies (Finder multi-select) first: the pasteboard may ALSO
      // carry a plain-text rendering, so check real file URLs before text.
      final filePaths = await _PasteboardChannel.getFilePaths();
      if (filePaths != null && filePaths.isNotEmpty) {
        if (filePaths != _lastClipboardContent) {
          _lastClipboardContent = filePaths;
          _lastTextHash = md5.convert(utf8.encode(filePaths)).toString();
          _lastImageHash = '';
          _recentText.markSeen(filePaths);
          final sourceApp = await _PasteboardChannel.getSourceApp();
          await _saveClipboardItem(filePaths, sourceApp: sourceApp);
        }
        _lastChangeCount = observedChangeCount ?? _lastChangeCount;
        return;
      }

      // Check for image first (screenshots)
      var handledImage = false;
      if (reader.canProvide(Formats.png)) {
        handledImage =
            await _readImageFromClipboard(reader, Formats.png, 'png');
      } else if (reader.canProvide(Formats.jpeg)) {
        handledImage =
            await _readImageFromClipboard(reader, Formats.jpeg, 'jpg');
      }

      if (handledImage) {
        _lastChangeCount = observedChangeCount ?? _lastChangeCount;
        return;
      }

      // Fall back to text
      if (reader.canProvide(Formats.plainText)) {
        final text = await reader.readValue(Formats.plainText);
        if (text != null && text.isNotEmpty) {
          // macOS: the native changeCount is the cheap "something changed"
          // signal. Linux/Windows have no counter — compare an MD5 of the
          // text instead, so re-copying the SAME text still appends a
          // copied_at (the server merges duplicates via appendCopiedAt).
          final textChanged = observedChangeCount != null
              ? (observedChangeCount != _lastChangeCount ||
                  text != _lastClipboardContent)
              : (text != _lastClipboardContent ||
                  md5.convert(utf8.encode(text)).toString() != _lastTextHash);
          if (textChanged) {
            // Skip recently-deleted content (don't re-add right after delete)
            if (_isRecentlyDeleted(text)) {
              _lastChangeCount = observedChangeCount ?? _lastChangeCount;
              return;
            }
            _lastClipboardContent = text;
            _lastTextHash = md5.convert(utf8.encode(text)).toString();
            _lastImageHash = ''; // Clear image hash when text is copied
            _recentText.markSeen(text);
            final sourceApp = await _PasteboardChannel.getSourceApp();
            await _saveClipboardItem(text, sourceApp: sourceApp);
          }
        }
      }
      // Only commit the count after a fully successful read pass so a failed
      // read (transient API error) is retried on the next tick.
      _lastChangeCount = observedChangeCount ?? _lastChangeCount;
    } catch (e) {
      // Fall back to Flutter's basic clipboard for text
      await _checkBasicClipboard();
    } finally {
      _isProcessingClipboard = false;
    }
  }

  Future<void> _checkBasicClipboard() async {
    try {
      final clipboardData = await Clipboard.getData(Clipboard.kTextPlain);
      final content = clipboardData?.text ?? '';

      if (content.isNotEmpty && content != _lastClipboardContent) {
        // Skip if it was just deleted (avoid re-adding)
        if (_isRecentlyDeleted(content)) {
          return;
        }
        _lastClipboardContent = content;
        _lastImageHash = '';
        _recentText.markSeen(content);
        final sourceApp = await _PasteboardChannel.getSourceApp();
        await _saveClipboardItem(content, sourceApp: sourceApp);
      }
    } catch (e) {
      print('Error checking basic clipboard: $e');
    }
  }

  Future<bool> _readImageFromClipboard(
      DataReader reader, FileFormat format, String extension) async {
    print('📸 Found $extension image on clipboard, attempting to read...');
    final completer = Completer<Uint8List?>();

    reader.getFile(format, (file) async {
      try {
        final stream = file.getStream();
        final chunks = <int>[];
        await for (final chunk in stream) {
          chunks.addAll(chunk);
        }
        if (chunks.isNotEmpty) {
          print('📸 Successfully read ${chunks.length} image bytes');
          completer.complete(Uint8List.fromList(chunks));
        } else {
          print('⚠️ Image stream returned 0 bytes');
          completer.complete(null);
        }
      } catch (e) {
        print('❌ Error reading image file stream: $e');
        completer.complete(null);
      }
    }, onError: (error) {
      print('❌ Error getting file from clipboard reader: $error');
      completer.complete(null);
    });

    // Hard timeout: if the pasteboard file provider never fires either
    // callback, waiting forever would leave _isProcessingClipboard stuck
    // at true and silently kill all future clipboard capture (seen live
    // 2026-11-11: no items ingested for 16 days after a wedged read).
    final imageData = await completer.future
        .timeout(const Duration(seconds: 5), onTimeout: () {
      print('⚠️ Image read timed out after 5s; skipping');
      return null;
    });
    if (imageData != null && imageData.isNotEmpty) {
      await _processImageData(imageData, extension);
      return true;
    } else {
      print('⚠️ Image data was null or empty, skipping image save');
      return false;
    }
  }

  Future<void> _processImageData(Uint8List imageData, String extension) async {
    // Calculate hash to detect duplicates
    final hash = md5.convert(imageData).toString();
    print(
        '📸 Image hash: $hash (lastImageHash=$_lastImageHash, inRing=${_recentImages.contains(hash)})');

    if (hash == _lastImageHash) {
      return; // Same image, skip
    }

    // Dedup-on-recopy for images (Maccy #1445 analogue): the single-slot
    // [_lastImageHash] only catches the immediately preceding image, so
    // img1 → img2 → img1 would re-save img1. The bounded ring catches that.
    if (_recentImages.contains(hash)) {
      _lastImageHash = hash;
      return;
    }

    _lastImageHash = hash;
    _recentImages.markSeen(hash);
    _lastClipboardContent = ''; // Clear text when image is copied

    print('📸 Screenshot detected! Size: ${imageData.length} bytes');

    // Save image to PocketBase
    final saved = await _saveImageClipboardItem(imageData, extension);
    if (!saved) {
      // Do not remember a hash for an image that never reached the server:
      // marking it seen here would make the copy permanently unpasteable from
      // history, since every later poll would treat it as a duplicate.
      _lastImageHash = '';
      _recentImages.forget(hash);
    }
  }

  DataFormat<Uint8List> _resolveImageFormat(String filename) {
    final lower = filename.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return Formats.jpeg;
    if (lower.endsWith('.gif')) return Formats.gif;
    if (lower.endsWith('.webp')) return Formats.webp;
    return Formats.png;
  }

  Future<void> copyImageFromClipboard(String recordId, String filename) async {
    try {
      final fileUrl = _pocketBaseService.buildFileUrl(
        collectionId: 'clipboard',
        recordId: recordId,
        filename: filename,
      );

      final response = await DiagnosticsService.instance.trackRequest(
        'GET',
        Uri.parse(fileUrl),
        note: 'clipboard file download',
        send: () => http.get(Uri.parse(fileUrl)),
      );
      if (response.statusCode != 200) {
        throw Exception('Failed to download image (${response.statusCode})');
      }

      final bytes = response.bodyBytes;
      if (bytes.isEmpty) {
        throw Exception('Downloaded image is empty');
      }

      final hash = md5.convert(bytes).toString();
      _lastImageHash = hash;
      _lastClipboardContent = '';

      final clipboard = SystemClipboard.instance;
      if (clipboard != null) {
        final writerItem = DataWriterItem();
        final format = _resolveImageFormat(filename);
        writerItem.add(format(bytes));
        await clipboard.write([writerItem]);
        return;
      }

      // Fallback: text marker so at least something is placed on clipboard
      await Clipboard.setData(const ClipboardData(text: '[image copied]'));
      _lastClipboardContent = '[image copied]';
    } catch (e) {
      print('Error copying image to clipboard: $e');
      rethrow;
    }
  }

  Future<void> _saveClipboardItem(String content, {String? sourceApp}) async {
    try {
      // Skip if content is empty
      if (content.isEmpty) {
        return;
      }

      if (_isRecentlyDeleted(content)) {
        return; // Don't recreate immediately after delete
      }

      // Check if the most recent item has the same content
      // Skip duplicate check if it fails - just save anyway
      // This prevents 400 errors from blocking clipboard monitoring
      bool shouldSkip = false;
      try {
        final recentItems = await _pocketBaseService.getClipboardItems(
          perPage: 1,
          sort: '-created_at',
        );

        // Only save if it's different from the most recent item
        if (recentItems.isNotEmpty &&
            recentItems.first.displayContent == content) {
          shouldSkip = true; // Skip duplicate
        }
      } catch (e) {
        // If checking fails, proceed to save anyway
        // This handles cases where API rules might fail or collections aren't ready
        print(
            'Warning: Could not check for duplicates, proceeding to save: $e');
      }

      if (shouldSkip) {
        return; // Skip duplicate
      }

      // If content is a URL and prefetching is enabled, initiate background metadata prefetching immediately
      final isUrl = ContentTypeDetector.detect(content) == ContentType.url;
      if (isUrl && prefetchUrlMetadata) {
        UrlMetadataService.instance.prefetch(content);
      }

      // Save the new clipboard item
      final createdItem = await _pocketBaseService.createClipboardItem(
        content,
        groupId: _activeGroupId,
        sourceApp: sourceApp,
      );

      // Jev Triage: Auto-categorize and tag (async, non-blocking)
      _triageAndTag(createdItem.id, content, sourceApp: sourceApp);

      // Persist the prefetched URL metadata to the PocketBase record
      if (isUrl && prefetchUrlMetadata) {
        UrlMetadataService.instance.prefetch(
          content,
          recordId: createdItem.id,
          pbService: _pocketBaseService,
        );
      }
    } catch (e) {
      print('Error saving clipboard item: $e');
      // Don't throw - clipboard monitoring should continue even if save fails
    }
  }

  /// Runs Triage on a newly-saved clipboard item and stores the
  /// category in the `ai` JSON field. Non-blocking: failures are logged
  /// but never interrupt the clipboard monitoring loop.
  Future<void> _triageAndTag(String recordId, String content,
      {String? sourceApp}) async {
    try {
      // Refresh S1 settings from PocketBase only if cache is expired (TTL 30s)
      final now = DateTime.now();
      if (_lastS1SettingsFetch == null ||
          now.difference(_lastS1SettingsFetch!) > _s1SettingsCacheTtl) {
        try {
          final settings = await _pocketBaseService.getAppSettings();
          _cachedS1Enabled = settings['s1_enabled'] as bool? ?? false;
          _cachedS1Endpoint = settings['s1_endpoint'] as String?;
          _cachedS1Model = settings['s1_model'] as String?;
          _cachedS1ApiKey = settings['s1_api_key'] as String?;
          _lastS1SettingsFetch = now;
        } catch (_) {
          // If PB read fails, retain current cached values
        }
      }

      final verdict = await JevTriageService.instance.triage(
        content,
        sourceApp: sourceApp,
        enableS1: _cachedS1Enabled,
        s1Endpoint: _cachedS1Endpoint,
        s1Model: _cachedS1Model,
        s1ApiKey: _cachedS1ApiKey,
      );

      // Project context inference (path/git mentions in clipboard text)
      final project = ProjectContextService.instance.inferProject(
        content,
        sourceApp: sourceApp,
      );

      // Store triage result in the ai JSON field via PocketBase
      await _pocketBaseService.updateRecordField(
        recordId,
        'ai',
        {
          '_triage': {
            'category': verdict.category,
            'confidence': verdict.confidence,
            'tags': verdict.suggestedTags,
            'transient': verdict.isTransient,
            'source_app': sourceApp ?? '',
            'triaged_at': DateTime.now().toIso8601String(),
            if (project != null) 'project': project,
          }
        },
      );
    } catch (e) {
      // Triage failure is non-fatal - the item is already saved
      debugPrint('Triage failed for $recordId: $e');
    }
  }

  /// Saves the captured image. Returns false when the upload failed, so the
  /// caller can release the dedup marker and allow a retry.
  Future<bool> _saveImageClipboardItem(
      Uint8List imageData, String extension) async {
    try {
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final filename = 'screenshot_$timestamp.$extension';

      await _pocketBaseService.createClipboardItemWithImage(
          imageData, filename);
      print('✅ Screenshot saved: $filename');
      return true;
    } catch (e) {
      print('Error saving image clipboard item: $e');
      return false;
    }
  }

  Future<void> copyToClipboard(String text) async {
    _lastClipboardContent = text;
    _recentText.markSeen(text);
    await Clipboard.setData(ClipboardData(text: text));
  }

  Future<String?> getClipboardText() async {
    final clipboardData = await Clipboard.getData(Clipboard.kTextPlain);
    return clipboardData?.text;
  }

  void dispose() {
    stopMonitoring();
  }

  /// Test seam: runs the real image pipeline (dedup check + upload) so the
  /// retry-on-failure behavior can be verified without a live pasteboard.
  @visibleForTesting
  Future<void> processImageForTest(Uint8List imageData, String extension) =>
      _processImageData(imageData, extension);

  /// Test seam: whether [hash] is currently remembered as an already-saved
  /// image, which is what suppresses duplicate uploads.
  @visibleForTesting
  bool hasRememberedImage(String hash) => _recentImages.contains(hash);
}
