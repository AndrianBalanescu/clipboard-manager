import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:ui' show Color, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'secret_redaction_service.dart';

/// True under flutter_test: `flutter test` sets FLUTTER_TEST in the env. The
/// coalesced notify uses Duration.zero in that case so no Timer survives a
/// widget test (flutter_test fails suites with pending timers).
final bool kIsTestMode =
    const bool.fromEnvironment('flutter.test', defaultValue: false) ||
        Platform.environment.containsKey('FLUTTER_TEST');

/// Severity of an application log record.
enum DiagLevel { debug, info, warn, error }

extension DiagLevelX on DiagLevel {
  String get label => name.toUpperCase();

  Color get color {
    switch (this) {
      case DiagLevel.debug:
        return const Color(0xFF8A8F98);
      case DiagLevel.info:
        return const Color(0xFF4C8DFF);
      case DiagLevel.warn:
        return const Color(0xFFF0A93B);
      case DiagLevel.error:
        return const Color(0xFFF0605E);
    }
  }
}

/// A single application log record (errors, warnings, notable events).
class DiagLogEntry {
  DiagLogEntry({
    required this.timestamp,
    required this.level,
    required this.tag,
    required this.message,
    this.error,
  });

  final DateTime timestamp;
  final DiagLevel level;
  final String tag;
  final String message;
  final String? error;

  @override
  String toString() =>
      '[${timestamp.toIso8601String()}] ${level.label} [$tag] $message'
      '${error == null ? '' : ' :: $error'}';
}

/// A completed outbound network request.
class NetworkEntry {
  NetworkEntry({
    required this.id,
    required this.timestamp,
    required this.method,
    required this.url,
    required this.durationMs,
    this.statusCode,
    this.responseBytes,
    this.note,
    this.error,
    this.soft = false,
  });

  final int id;
  final DateTime timestamp;
  final String method;
  final String url;
  final int durationMs;
  final int? statusCode;
  final int? responseBytes;
  final String? note;
  final String? error;

  /// Expected-to-fail exchange (service discovery probes): visible in the
  /// Network tab but never counted as a failure and never mirrored into the
  /// Logs tab — "Ollama is not running" is not an error.
  final bool soft;

  bool get failed =>
      !soft && (error != null || (statusCode != null && statusCode! >= 400));

  /// Like [failed] but includes soft outcomes — used by the UI to colour a
  /// probe's non-2xx status neutrally instead of red.
  bool get isFailureLike =>
      error != null || (statusCode != null && statusCode! >= 400);

  String get host {
    final uri = Uri.tryParse(url);
    final host = uri?.host ?? '';
    return host.isEmpty ? url : host;
  }

  String get shortStatus =>
      error != null ? 'ERR' : (statusCode?.toString() ?? '—');

  @override
  String toString() =>
      '$method $url -> ${error ?? statusCode} (${durationMs}ms)';
}

/// App-wide observability hub.
///
/// Everything the app does that can fail is recorded here so the user has a
/// PocketBase-style "logs" experience inside Flutter: outbound requests
/// (method, URL, status, latency, body size), application log records, and
/// aggregate stats. Nothing is persisted across restarts on purpose — this is
/// a live diagnostic surface, not an audit trail.
///
/// The service is a per-engine singleton: the main window and the settings
/// window run in separate isolates, each keeps its own buffers, and both show
/// the same bottom-left diagnostics bar.
class DiagnosticsService extends ChangeNotifier {
  DiagnosticsService._();

  static final DiagnosticsService instance = DiagnosticsService._();

  static const int maxNetworkEntries = 400;
  static const int maxLogEntries = 800;
  static const Duration requestTimeout = Duration(seconds: 20);

  final DateTime startedAt = DateTime.now();

  final List<NetworkEntry> _network = <NetworkEntry>[];
  final List<DiagLogEntry> _logs = <DiagLogEntry>[];
  final Queue<int> _inFlightIds = Queue<int>();
  static const int _maxIngestedIds = 2000;
  final Set<String> _ingestedServerIds = <String>{};

  int _nextId = 1;
  int _totalRequests = 0;
  int _failedRequests = 0;
  int _totalDurationMs = 0;
  bool _hooksInstalled = false;

  // ────────────────────────── Getters ──────────────────────────

  List<NetworkEntry> get network => List<NetworkEntry>.unmodifiable(_network);
  List<DiagLogEntry> get logs => List<DiagLogEntry>.unmodifiable(_logs);
  int get inFlight => _inFlightIds.length;
  int get totalRequests => _totalRequests;
  int get failedRequests => _failedRequests;
  double get avgDurationMs =>
      _totalRequests == 0 ? 0 : _totalDurationMs / _totalRequests;
  Duration get uptime => DateTime.now().difference(startedAt);

  int get errorLogCount =>
      _logs.where((l) => l.level == DiagLevel.error).length;
  int get warnLogCount => _logs.where((l) => l.level == DiagLevel.warn).length;

  /// Completed requests grouped by HTTP status class (2xx, 4xx, ...).
  ///
  /// Non-HTTP tasks recorded via [trackTask] have no status code and no error
  /// (a successful rerank/embedding call, for example). They are grouped under
  /// `task` instead of being force-unwrapped — that null check used to throw
  /// while the Diagnostics panel was building and blanked the whole dialog.
  Map<String, int> get statusBreakdown {
    final counts = <String, int>{};
    for (final entry in _network) {
      final String key;
      if (entry.error != null) {
        key = 'network';
      } else if (entry.statusCode == null) {
        key = 'task';
      } else {
        key = '${entry.statusCode! ~/ 100}xx';
      }
      counts[key] = (counts[key] ?? 0) + 1;
    }
    return counts;
  }

  /// Completed requests grouped by host, most active first.
  Map<String, int> get hostBreakdown {
    final counts = <String, int>{};
    for (final entry in _network) {
      counts[entry.host] = (counts[entry.host] ?? 0) + 1;
    }
    final sorted = _sortedByCount(counts);
    return sorted;
  }

  // ────────────────────────── Logging ──────────────────────────

  /// Coalesced notification: diagnostics events arrive in bursts (server log
  /// sync backfill, AI retry loops, streaming network entries). Calling
  /// notifyListeners() per event made every open Logs/Net panel rebuild its
  /// whole ListView per entry — visibly freezing the Settings window. Batches
  /// all notifications into one per-frame tick instead.
  Timer? _notifyTimer;
  void _scheduleNotify() {
    if (kIsTestMode) {
      // Test binding treats any pending Timer as an invariant failure. Notify
      // synchronously — still coalescing per synchronous burst only matters
      // under the real event loop.
      notifyListeners();
      return;
    }
    _notifyTimer ??= Timer(const Duration(milliseconds: 250), () {
      _notifyTimer = null;
      notifyListeners();
    });
  }

  /// Cancels any pending coalesced notification. Called after each test's
  /// teardown-adjacent assertions (flutter_test fails on pending timers) so
  /// suites that only touch the buffers stay timer-clean.
  @visibleForTesting
  void cancelPendingNotify() {
    _notifyTimer?.cancel();
    _notifyTimer = null;
  }

  void log(
    DiagLevel level,
    String tag,
    String message, {
    Object? error,
    bool notify = true,
  }) {
    final safeMessage = SecretRedactionService.instance.redactSecrets(message);
    final safeError = error == null
        ? null
        : SecretRedactionService.instance.redactSecrets(error.toString());

    _logs.add(DiagLogEntry(
      timestamp: DateTime.now(),
      level: level,
      tag: tag,
      message: safeMessage,
      error: safeError,
    ));
    if (_logs.length > maxLogEntries) {
      _logs.removeRange(0, _logs.length - maxLogEntries);
    }

    // Mirror actionable records to the console so `flutter run` output stays
    // useful; debug/info stay in-app only (they would flood the terminal).
    if (level == DiagLevel.warn || level == DiagLevel.error) {
      debugPrint('[${level.label}] [$tag] $safeMessage'
          '${safeError == null ? '' : ' :: $safeError'}');
    }

    if (notify) _scheduleNotify();
  }

  void debug(String tag, String message) => log(DiagLevel.debug, tag, message);
  void info(String tag, String message) => log(DiagLevel.info, tag, message);
  void warn(String tag, String message, {Object? error}) =>
      log(DiagLevel.warn, tag, message, error: error);
  void error(String tag, String message, {Object? error}) =>
      log(DiagLevel.error, tag, message, error: error);

  /// Merges a server-side log record (PocketBase hook → `app_logs` collection)
  /// into the local buffer, so hook outcomes sit next to client-side logs in
  /// the same viewer. Deduplicated by record id: the initial backfill and the
  /// realtime stream can overlap without double-counting.
  void ingestServerLog(Map<String, dynamic> record, {bool notify = true}) {
    final id = record['id']?.toString();
    if (id != null && !_ingestedServerIds.add(id)) return;

    final level = switch (record['level']?.toString().toLowerCase()) {
      'error' => DiagLevel.error,
      'warn' => DiagLevel.warn,
      'debug' => DiagLevel.debug,
      _ => DiagLevel.info,
    };

    final rawMessage = record['message']?.toString() ?? '';
    final rawDetails = record['details']?.toString() ?? '';
    final createdAt = DateTime.tryParse(record['created_at']?.toString() ?? '');
    final redact = SecretRedactionService.instance;

    _logs.add(DiagLogEntry(
      timestamp: createdAt ?? DateTime.now(),
      level: level,
      tag: 'pb/${record['tag']?.toString() ?? 'server'}',
      message: redact.redactSecrets(rawMessage),
      error: rawDetails.isEmpty ? null : redact.redactSecrets(rawDetails),
    ));
    if (_logs.length > maxLogEntries) {
      _logs.removeRange(0, _logs.length - maxLogEntries);
    }
    if (_ingestedServerIds.length > _maxIngestedIds) {
      // LinkedHashSet iterates in insertion order, so this drops the oldest
      // ids first and keeps dedupe effective across a long session.
      while (_ingestedServerIds.length > _maxIngestedIds) {
        _ingestedServerIds.remove(_ingestedServerIds.first);
      }
    }

    if (notify) _scheduleNotify();
  }

  void clearLogs() {
    _logs.clear();
    notifyListeners();
  }

  void clearNetwork() {
    _network.clear();
    _totalRequests = 0;
    _failedRequests = 0;
    _totalDurationMs = 0;
    notifyListeners();
  }

  void clearAll() {
    _logs.clear();
    _network.clear();
    _totalRequests = 0;
    _failedRequests = 0;
    _totalDurationMs = 0;
    notifyListeners();
  }

  // ────────────────────────── Network tracking ──────────────────────────

  /// Wraps an HTTP exchange, recording latency, status, response size and any
  /// transport error. Rethrows whatever the underlying call threw so callers
  /// keep their own error handling.
  Future<http.Response> trackRequest(
    String method,
    Uri url, {
    required Future<http.Response> Function() send,
    String? note,
    String? requestBody,
    Duration timeout = requestTimeout,
    bool soft = false,
  }) async {
    final id = _nextId++;
    _inFlightIds.add(id);
    _scheduleNotify();

    final stopwatch = Stopwatch()..start();
    try {
      final res = await send().timeout(timeout);
      stopwatch.stop();
      _record(
        id: id,
        method: method,
        url: url.toString(),
        durationMs: stopwatch.elapsedMilliseconds,
        statusCode: res.statusCode,
        responseBytes: utf8Length(res.body),
        note: note,
        requestBody: requestBody,
        responseBody: res.statusCode >= 400 ? res.body : null,
        soft: soft,
      );
      return res;
    } catch (e) {
      stopwatch.stop();
      _record(
        id: id,
        method: method,
        url: url.toString(),
        durationMs: stopwatch.elapsedMilliseconds,
        error: e.toString(),
        note: note,
        requestBody: requestBody,
        soft: soft,
      );
      rethrow;
    } finally {
      _inFlightIds.remove(id);
      _scheduleNotify();
    }
  }

  /// Tracks any async operation that is not a raw HTTP exchange (service test
  /// helpers, PocketBase SDK calls, ...). Records duration and failures only.
  Future<T> trackTask<T>(
    String label,
    Future<T> Function() run, {
    void Function(T result)? onSuccess,
  }) async {
    final id = _nextId++;
    _inFlightIds.add(id);
    _scheduleNotify();

    final stopwatch = Stopwatch()..start();
    try {
      final result = await run();
      stopwatch.stop();
      int? status;
      if (result is http.Response) status = result.statusCode;
      _record(
        id: id,
        method: 'TASK',
        url: label,
        durationMs: stopwatch.elapsedMilliseconds,
        statusCode: status,
      );
      onSuccess?.call(result);
      return result;
    } catch (e) {
      stopwatch.stop();
      _record(
        id: id,
        method: 'TASK',
        url: label,
        durationMs: stopwatch.elapsedMilliseconds,
        error: e.toString(),
      );
      rethrow;
    } finally {
      _inFlightIds.remove(id);
      _scheduleNotify();
    }
  }

  void _record({
    required int id,
    required String method,
    required String url,
    required int durationMs,
    int? statusCode,
    int? responseBytes,
    String? error,
    String? note,
    String? requestBody,
    String? responseBody,
    bool soft = false,
  }) {
    final redact = SecretRedactionService.instance;
    final detail = <String>[
      if (requestBody != null && requestBody.isNotEmpty)
        'req: ${redact.redactSecrets(_truncate(requestBody, 400))}',
      if (responseBody != null && responseBody.isNotEmpty)
        'res: ${redact.redactSecrets(_truncate(responseBody, 400))}',
    ].join('\n');

    _network.insert(
      0,
      NetworkEntry(
        id: id,
        timestamp: DateTime.now(),
        method: method,
        url: redact.redactSecrets(url),
        durationMs: durationMs,
        statusCode: statusCode,
        responseBytes: responseBytes,
        note: note == null || note.isEmpty
            ? (detail.isEmpty ? null : detail)
            : (detail.isEmpty
                ? redact.redactSecrets(note)
                : '${redact.redactSecrets(note)}\n$detail'),
        error: error == null ? null : redact.redactSecrets(error),
        soft: soft,
      ),
    );
    if (_network.length > maxNetworkEntries) {
      _network.removeRange(0, _network.length - maxNetworkEntries);
    }

    _totalRequests++;
    _totalDurationMs += durationMs;

    final failureLike =
        error != null || (statusCode != null && statusCode >= 400);
    // Soft exchanges (discovery probes, health checks) are expected to fail
    // when the service is simply not running: they stay visible in the
    // Network tab but never inflate the failure counter or the error log.
    if (failureLike && !soft) {
      _failedRequests++;
      log(
        DiagLevel.error,
        'net',
        '$method $url failed: ${error ?? 'HTTP $statusCode'} (${durationMs}ms)',
        notify: false,
      );
    }

    _scheduleNotify();
  }

  // ────────────────────────── Global hooks ──────────────────────────

  /// Captures framework errors and uncaught async errors into the log buffer
  /// so "nothing is observable" stops being true for the Flutter side.
  void installGlobalErrorHooks() {
    if (_hooksInstalled) return;
    _hooksInstalled = true;

    final previousFlutterHandler = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      log(
        DiagLevel.error,
        'flutter',
        details.exceptionAsString(),
        error: details.stack == null
            ? details.exception
            : '${details.exception}\n${details.stack}',
        notify: false,
      );
      if (previousFlutterHandler != null) {
        previousFlutterHandler(details);
      } else {
        FlutterError.presentError(details);
      }
    };

    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      log(
        DiagLevel.error,
        'uncaught',
        'Uncaught asynchronous error',
        error: '$error\n$stack',
      );
      // Keep the desktop app alive: the user can read the failure in the
      // Logs tab instead of the process dying with a console-only trace.
      return true;
    };
  }

  // ────────────────────────── Helpers ──────────────────────────

  static Map<String, int> _sortedByCount(Map<String, int> counts) {
    final entries = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return Map<String, int>.fromEntries(entries);
  }

  static int utf8Length(String value) => utf8.encode(value).length;

  static String _truncate(String value, int max) =>
      value.length <= max ? value : '${value.substring(0, max)}…';
}
