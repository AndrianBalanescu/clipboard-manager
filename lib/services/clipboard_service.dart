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

  /// Hard cap on the platform-channel round trip. A native handler that never
  /// replies must not be able to wedge the capture loop.
  static const Duration _channelTimeout = Duration(seconds: 2);

  /// Returns the system pasteboard change count, or null when the native
  /// implementation is unavailable (non-macOS platforms).
  static Future<int?> getChangeCount() async {
    try {
      return await _channel
          .invokeMethod<int>('getChangeCount')
          .timeout(_channelTimeout);
    } on MissingPluginException catch (e) {
      DiagnosticsService.instance.warn('pasteboard',
          'getChangeCount missing native plugin; falling back to content reads',
          error: e);
      return null;
    } on PlatformException catch (e) {
      DiagnosticsService.instance.warn('pasteboard',
          'getChangeCount failed; falling back to content reads', error: e);
      return null;
    } on TimeoutException catch (e) {
      DiagnosticsService.instance.error('pasteboard',
          'getChangeCount timed out after ${_channelTimeout.inSeconds}s; native pasteboard bridge may be wedged',
          error: e);
      return null;
    }
  }

  /// Returns the name of the frontmost application, or null when the native
  /// implementation is unavailable (non-macOS platforms).
  static Future<String?> getSourceApp() async {
    try {
      return await _channel
          .invokeMethod<String>('getSourceApp')
          .timeout(_channelTimeout);
    } on MissingPluginException catch (e) {
      DiagnosticsService.instance.warn('pasteboard',
          'getSourceApp missing native plugin; source app will be unknown',
          error: e);
      return null;
    } on PlatformException catch (e) {
      DiagnosticsService.instance.warn('pasteboard',
          'getSourceApp failed; source app will be unknown', error: e);
      return null;
    } on TimeoutException catch (e) {
      DiagnosticsService.instance.warn('pasteboard',
          'getSourceApp timed out; source app will be unknown', error: e);
      return null;
    }
  }

  /// Returns newline-joined file:// URLs when the pasteboard holds copied
  /// files (Finder/Explorer multi-copy), or null when none are present.
  static Future<String?> getFilePaths() async {
    try {
      return await _channel
          .invokeMethod<String>('getFilePaths')
          .timeout(_channelTimeout);
    } on MissingPluginException catch (e) {
      DiagnosticsService.instance.warn('pasteboard',
          'getFilePaths missing native plugin; file-copy capture unavailable',
          error: e);
      return null;
    } on PlatformException catch (e) {
      DiagnosticsService.instance.error('pasteboard',
          'getFilePaths failed; Finder file-copy capture unavailable',
          error: e);
      return null;
    } on TimeoutException catch (e) {
      DiagnosticsService.instance.error('pasteboard',
          'getFilePaths timed out after ${_channelTimeout.inSeconds}s; Finder file-copy capture unavailable',
          error: e);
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
  bool _lastImageProcessedSuccessfully = true;
  int? _lastChangeCount;
  final Map<String, DateTime> _recentlyDeleted =
      {}; // normalized content -> timestamp

  // ── Capture health / watchdog ─────────────────────────────────────────
  // The polling loop used to hang forever if any awaited call (pasteboard
  // read, PocketBase save) never returned: `_isProcessingClipboard` stayed
  // true for the rest of the process while the UI looked perfectly alive.
  // That is the "app keeps running but stops recording clips" failure.
  Timer? _watchdogTimer;
  DateTime? _passStartedAt;

  /// Last moment the in-flight pass made observable progress. The watchdog
  /// measures silence since this beat, not total pass age: a legitimately slow
  /// pass (reader 5s + files 2s + sourceApp 2s + dedupe 10s + save 15s) can
  /// exceed any fixed total, and a false "stuck" alarm would orphan a healthy
  /// pass. Only an await that never returns produces a long silence.
  DateTime? _passLastActivityAt;
  int _passGeneration = 0;
  int _consecutiveFailures = 0;
  DateTime? _lastFailureNotifiedAt;
  DateTime? _lastSuccessfulSaveAt;
  bool _captureHealthy = true;

  /// A pass that has produced no progress for this long is considered wedged
  /// and is forcibly released by the watchdog. Every await boundary in the
  /// pass refreshes the beat, so this only fires on a genuinely dead call.
  ///
  /// Must stay strictly greater than the outer save timeout (30 s): the save
  /// is one await, so a slow-but-working save produces exactly one 30 s gap of
  /// silence. Equal values would release a healthy pass mid-flight.
  static const Duration _passTimeout = Duration(seconds: 45);

  /// Last time the poll timer fired. A healthy 1s timer refreshes this every
  /// second, so a gap beyond [_pollSilenceLimit] means the timer itself died.
  DateTime? _lastPollAt;
  static const Duration _pollSilenceLimit = Duration(seconds: 30);
  static const Duration _watchdogTick = Duration(seconds: 5);

  /// Fired when capture starts failing or a pass wedges. [main] wires this to
  /// a native macOS notification so a silent stop can never happen again.
  void Function(String message, Object? error)? onCaptureFailure;

  /// Fired once when capture works again after a failure streak.
  void Function(String message)? onCaptureRecovered;

  bool get isCaptureHealthy => _captureHealthy;
  int get consecutiveFailures => _consecutiveFailures;
  DateTime? get lastSuccessfulSaveAt => _lastSuccessfulSaveAt;

  /// 0 while capture is healthy, otherwise the consecutive failure count.
  /// The dock header listens to this so a silent stop is impossible to miss
  /// even if the user denied notification permission.
  final ValueNotifier<int> captureHealth = ValueNotifier<int>(0);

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

  bool get isMonitoring => _isMonitoring;

  /// Ensures the capture poller is running after system sleep/resume. This is
  /// safe to call repeatedly and preserves the configured polling interval.
  void ensureMonitoring() {
    if (_isMonitoring && _timer?.isActive == true) return;
    DiagnosticsService.instance.warn(
      'clipboard',
      'Capture monitor was inactive on resume; restarting the poll timer',
    );
    _isMonitoring = false;
    startMonitoring(interval: _pollInterval);
  }

  void startMonitoring({Duration interval = const Duration(seconds: 1)}) {
    if (_isMonitoring) return;

    _isMonitoring = true;
    _pollInterval = interval;
    _startPollTimer();
    // Failguard: independently of the capture timer, verify that a pass is not
    // stuck. A periodic timer alone cannot recover from an await that never
    // completes — this one can, and it reports loudly when it does.
    _watchdogTimer = Timer.periodic(_watchdogTick, (_) {
      _checkForWedgedPass();
      _checkPollTimerAlive();
    });
    DiagnosticsService.instance.info(
      'clipboard',
      'Clipboard capture watcher started '
      '(poll ${interval.inMilliseconds}ms, watchdog ${_watchdogTick.inSeconds}s)',
    );
  }

  void stopMonitoring() {
    if (_isMonitoring) {
      DiagnosticsService.instance.info(
        'clipboard',
        'Clipboard capture watcher stopped',
      );
    }
    _timer?.cancel();
    _timer = null;
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    _isMonitoring = false;
  }

  Duration _pollInterval = const Duration(seconds: 1);

  void _startPollTimer() {
    _timer?.cancel();
    _lastPollAt = DateTime.now();
    _timer = Timer.periodic(_pollInterval, (_) => _checkClipboard());
  }

  /// Recreates the poll timer when the pasteboard has not been polled for
  /// [_pollSilenceLimit]. The watchdog only frees a wedged pass; this restarts
  /// the timer that drives captures, so a dead timer cannot silently stop
  /// recording. The cause is logged with its reason.
  void _checkPollTimerAlive() {
    if (!_isMonitoring) return;
    final last = _lastPollAt;
    if (last == null) return;
    final silentFor = DateTime.now().difference(last);
    if (silentFor < _pollSilenceLimit) return;
    _registerFailure(
      'Capture poll timer was silent for ${silentFor.inSeconds}s; '
      'recreated the timer. Copies made during this interval may be missing.',
      null,
    );
    _startPollTimer();
  }

  /// Releases the in-flight pass when it has stopped making progress for far
  /// longer than any legitimate clipboard read + save could take, then reports
  /// the wedge.
  void _checkForWedgedPass() {
    if (!_isProcessingClipboard) return;
    final lastBeat = _passLastActivityAt ?? _passStartedAt;
    if (lastBeat == null) return;
    final silentFor = DateTime.now().difference(lastBeat);
    if (silentFor < _passTimeout) return;

    // Orphan the hung pass: bumping the generation makes its eventual
    // completion ignore all state commits, so it cannot clobber a newer pass.
    _passGeneration++;
    _isProcessingClipboard = false;
    _passStartedAt = null;
    _passLastActivityAt = null;
    _registerFailure(
      'Clipboard capture was stuck for ${silentFor.inSeconds}s '
      '(a pasteboard read or PocketBase request never returned). '
      'Watchdog released it; capture is retrying.',
      null,
    );
  }

  /// Records progress for the in-flight pass (see [_passLastActivityAt]).
  void _beat() {
    _passLastActivityAt = DateTime.now();
  }

  /// Records a capture failure. Logs on the first failure and then every 30th
  /// consecutive one (so a dead backend cannot flood the 800-entry log ring),
  /// and notifies at most once every two minutes.
  void _registerFailure(String message, Object? error) {
    _consecutiveFailures++;
    _captureHealthy = false;
    captureHealth.value = _consecutiveFailures;
    if (_consecutiveFailures == 1 || _consecutiveFailures % 30 == 0) {
      DiagnosticsService.instance.error(
        'clipboard',
        '$_consecutiveFailures consecutive capture failures. Last: $message',
        error: error,
      );
    }
    final now = DateTime.now();
    final last = _lastFailureNotifiedAt;
    if (last == null || now.difference(last) >= const Duration(minutes: 2)) {
      _lastFailureNotifiedAt = now;
      onCaptureFailure?.call(message, error);
    }
  }

  /// Marks the capture path healthy again after a failure streak.
  void _registerSuccess() {
    _lastSuccessfulSaveAt = DateTime.now();
    _captureHealthy = true;
    captureHealth.value = 0;
    if (_consecutiveFailures == 0) return;
    _consecutiveFailures = 0;
    DiagnosticsService.instance.info(
      'clipboard',
      'Clipboard capture recovered',
    );
    onCaptureRecovered?.call('Clipboard capture is recording again.');
  }

  Future<void> _checkClipboard() async {
    _lastPollAt = DateTime.now();
    if (_isProcessingClipboard) return;
    _isProcessingClipboard = true;
    _passStartedAt = DateTime.now();
    _passLastActivityAt = _passStartedAt;
    final passGeneration = ++_passGeneration;
    int? observedChangeCount;
    try {
      // Cheap change-detection: skip the full read (and the per-second
      // image decode + MD5) unless the pasteboard actually changed.
      final changeCount = await _PasteboardChannel.getChangeCount();
      _beat();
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

      final reader = await clipboard.read().timeout(const Duration(seconds: 5));
      _beat();

      // File copies (Finder multi-select) first: the pasteboard may ALSO
      // carry a plain-text rendering, so check real file URLs before text.
      final filePaths = await _PasteboardChannel.getFilePaths();
      _beat();
      if (filePaths != null && filePaths.isNotEmpty) {
        // Mirror the text branch: a re-copy of the same files (Finder copy of
        // the same selection again) must still reach the server so the hook can
        // append a copied_at event. Only a genuinely unchanged changeCount
        // short-circuits.
        final filesChanged = observedChangeCount != null
            ? (observedChangeCount != _lastChangeCount ||
                filePaths != _lastClipboardContent)
            : filePaths != _lastClipboardContent;
        if (filesChanged) {
          final sourceApp = await _PasteboardChannel.getSourceApp();
          _beat();
          final saved =
              await _saveClipboardItem(filePaths, sourceApp: sourceApp);
          _beat();
          // A watchdog release bumps the generation while this pass is still
          // unwinding. A released pass may finish its save, but it must never
          // overwrite the state a newer pass owns.
          if (saved && passGeneration == _passGeneration) {
            _lastClipboardContent = filePaths;
            _lastTextHash = md5.convert(utf8.encode(filePaths)).toString();
            _lastImageHash = '';
            _recentText.markSeen(filePaths);
          }
        }
        if (passGeneration == _passGeneration &&
            _lastClipboardContent == filePaths) {
          _lastChangeCount = observedChangeCount ?? _lastChangeCount;
        }
        return;
      }

      // Check for image first (screenshots)
      var handledImage = false;
      var clipboardSaveSucceeded = true;
      _lastImageProcessedSuccessfully = true;
      if (reader.canProvide(Formats.png)) {
        handledImage =
            await _readImageFromClipboard(reader, Formats.png, 'png');
        _beat();
      } else if (reader.canProvide(Formats.jpeg)) {
        handledImage =
            await _readImageFromClipboard(reader, Formats.jpeg, 'jpg');
        _beat();
      }

      if (handledImage) {
        clipboardSaveSucceeded = _lastImageProcessedSuccessfully;
        if (clipboardSaveSucceeded && passGeneration == _passGeneration) {
          _lastChangeCount = observedChangeCount ?? _lastChangeCount;
        }
        return;
      }

      // Fall back to text
      if (reader.canProvide(Formats.plainText)) {
        final text = await reader
            .readValue(Formats.plainText)
            .timeout(const Duration(seconds: 5));
        _beat();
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
              if (passGeneration == _passGeneration) {
                _lastChangeCount = observedChangeCount ?? _lastChangeCount;
              }
              return;
            }
            final sourceApp = await _PasteboardChannel.getSourceApp();
            _beat();
            final saved = await _saveClipboardItem(text, sourceApp: sourceApp);
            _beat();
            clipboardSaveSucceeded = saved;
            if (saved && passGeneration == _passGeneration) {
              _lastClipboardContent = text;
              _lastTextHash = md5.convert(utf8.encode(text)).toString();
              _lastImageHash = ''; // Clear image hash when text is copied
              _recentText.markSeen(text);
            }
          }
        }
      }
      // Only commit the count after a fully successful read pass so a failed
      // read or save (transient API error) is retried on the next tick.
      if (clipboardSaveSucceeded && passGeneration == _passGeneration) {
        _lastChangeCount = observedChangeCount ?? _lastChangeCount;
      }
    } catch (e) {
      _registerFailure(
        'Clipboard read failed; falling back to basic text reader',
        e,
      );
      // Fall back to Flutter's basic clipboard for text
      await _checkBasicClipboard();
    } finally {
      // A watchdog reset bumps the generation while this pass is still
      // unwinding; in that case it must not clear the flag a newer pass owns.
      if (passGeneration == _passGeneration) {
        _isProcessingClipboard = false;
        _passStartedAt = null;
      }
    }
  }

  Future<void> _checkBasicClipboard() async {
    try {
      final clipboardData = await Clipboard.getData(Clipboard.kTextPlain)
          .timeout(const Duration(seconds: 5));
      _beat();
      final content = clipboardData?.text ?? '';

      if (content.isNotEmpty && content != _lastClipboardContent) {
        // Skip if it was just deleted (avoid re-adding)
        if (_isRecentlyDeleted(content)) {
          return;
        }
        final sourceApp = await _PasteboardChannel.getSourceApp();
        if (await _saveClipboardItem(content, sourceApp: sourceApp)) {
          _lastClipboardContent = content;
          _lastImageHash = '';
          _recentText.markSeen(content);
        }
      }
    } catch (e) {
      _registerFailure('Basic clipboard text read failed', e);
    }
  }

  Future<bool> _readImageFromClipboard(
      DataReader reader, FileFormat format, String extension) async {
    print('📸 Found $extension image on clipboard, attempting to read...');
    final completer = Completer<Uint8List?>();
    ReadProgress? readProgress;

    // The stream callback and its onError can both fire; completing a
    // Completer twice throws StateError inside the pasteboard callback, which
    // is invisible to the capture loop.
    void finish(Uint8List? value) {
      if (!completer.isCompleted) completer.complete(value);
    }

    readProgress = reader.getFile(format, (file) async {
      try {
        final stream = file.getStream();
        final chunks = <int>[];
        await for (final chunk in stream) {
          chunks.addAll(chunk);
        }
        if (chunks.isNotEmpty) {
          print('📸 Successfully read ${chunks.length} image bytes');
          finish(Uint8List.fromList(chunks));
        } else {
          print('⚠️ Image stream returned 0 bytes');
          finish(null);
        }
      } catch (e) {
        DiagnosticsService.instance.error(
            'clipboard', 'Native image file stream failed for $extension',
            error: e);
        finish(null);
      }
    }, onError: (error) {
      DiagnosticsService.instance.error(
          'clipboard', 'Native image reader callback failed for $extension',
          error: error);
      finish(null);
    });
    if (readProgress == null) {
      DiagnosticsService.instance.error(
          'clipboard',
          'Native image reader returned no progress handle for $extension; '
          'clipboard advertised the format but the reader could not open it');
      finish(null);
    }

    // Hard timeout: if the pasteboard file provider never fires either
    // callback, waiting forever would leave _isProcessingClipboard stuck
    // at true and silently kill all future clipboard capture (seen live
    // 2026-11-11: no items ingested for 16 days after a wedged read).
    final imageData = await completer.future.timeout(const Duration(seconds: 5),
        onTimeout: () {
      readProgress?.cancel();
      DiagnosticsService.instance.error(
          'clipboard',
          'Native image reader timed out after 5s for $extension; '
          'requested cancellation. Check macOS pasteboard/Files provider availability.');
      return null;
    });
    if (imageData != null && imageData.isNotEmpty) {
      await _processImageData(imageData, extension);
      return true;
    } else {
      print('⚠️ Image data was null or empty, skipping image save');
      // Do NOT let the caller commit the change count: that would mark this
      // image as handled and the copy would never be retried or recorded.
      _lastImageProcessedSuccessfully = false;
      _registerFailure(
        'Could not read the copied image from the pasteboard',
        TimeoutException('Image pasteboard read returned no data'),
      );
      return false;
    }
  }

  Future<void> _processImageData(Uint8List imageData, String extension) async {
    // Calculate hash to detect duplicates
    final hash = md5.convert(imageData).toString();
    print(
        '📸 Image hash: $hash (lastImageHash=$_lastImageHash, inRing=${_recentImages.contains(hash)})');

    if (hash == _lastImageHash) {
      _lastImageProcessedSuccessfully = true;
      return; // Same image, skip
    }

    // Dedup-on-recopy for images (Maccy #1445 analogue): the single-slot
    // [_lastImageHash] only catches the immediately preceding image, so
    // img1 → img2 → img1 would re-save img1. The bounded ring catches that.
    if (_recentImages.contains(hash)) {
      _lastImageHash = hash;
      _lastImageProcessedSuccessfully = true;
      return;
    }

    _lastImageHash = hash;
    _recentImages.markSeen(hash);
    _lastClipboardContent = ''; // Clear text when image is copied

    print('📸 Screenshot detected! Size: ${imageData.length} bytes');

    // Save image to PocketBase
    final saved = await _saveImageClipboardItem(imageData, extension);
    _lastImageProcessedSuccessfully = saved;
    if (!saved) {
      // Do not remember a hash for an image that never reached the server:
      // marking it seen here would make the copy permanently unpasteable from
      // history, since every later poll would treat it as a duplicate.
      _lastImageHash = '';
      _recentImages.forget(hash);
      _lastClipboardContent = '';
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

  Future<bool> _saveClipboardItem(String content, {String? sourceApp}) async {
    try {
      // Skip if content is empty
      if (content.isEmpty) {
        return true;
      }

      if (_isRecentlyDeleted(content)) {
        return true; // Don't recreate immediately after delete
      }

      // Dedupe and copy-event accounting are owned by the server hook: a POST
      // whose text already exists calls appendCopiedAt() on that record and
      // returns it. The previous client-side "same as the most recent item"
      // check silently dropped re-copies, so copied_at never grew and the
      // statistics under-counted real copy events.
      _beat();

      // If content is a URL and prefetching is enabled, initiate background metadata prefetching immediately
      final isUrl = ContentTypeDetector.detect(content) == ContentType.url;
      if (isUrl && prefetchUrlMetadata) {
        UrlMetadataService.instance.prefetch(content);
      }

      // Save the new clipboard item
      final createdItem = await _pocketBaseService
          .createClipboardItem(
            content,
            groupId: _activeGroupId,
            sourceApp: sourceApp,
          )
          // Must exceed the callee's own budget (12s POST + 8s fetch = 20s).
          // A shorter outer timeout can fire after the record was already
          // created, and the retry then appends a second copied_at for one copy.
          .timeout(const Duration(seconds: 30));
      _beat();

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
      _registerSuccess();
      return true;
    } catch (e) {
      _registerFailure(
        'Could not save copied content to clipboard history',
        e,
      );
      // Don't throw - clipboard monitoring should continue even if save fails
      return false;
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
        } catch (e) {
          // If PB read fails, retain current cached values
          DiagnosticsService.instance.warn('clipboard',
              'S1 settings refresh failed; using cached values', error: e);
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
      _beat();
      print('✅ Screenshot saved: $filename');
      _registerSuccess();
      return true;
    } catch (e) {
      print('Error saving image clipboard item: $e');
      _registerFailure(
        'Could not save copied image to clipboard history',
        e,
      );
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
