import 'diagnostics_service.dart';
import 'pocketbase_service.dart';

/// Mirrors PocketBase hook logs (the `app_logs` collection written by
/// `logServerEvent` in db/pb_hooks) into the in-app Logs tab.
///
/// One instance per engine window (main dock and settings run separately):
/// recent records are backfilled on start, then the realtime stream keeps the
/// buffer current so hook-side AI/embedding failures appear next to
/// client-side network and error logs in the same viewer.
class ServerLogSync {
  ServerLogSync(this._pb);

  final PocketBaseService _pb;
  bool _started = false;
  void Function()? _unsubscribe;
  int _retryAttempt = 0;
  bool _retryPending = false;

  bool get isStarted => _started;

  Future<void> start({int backfill = 100}) async {
    if (_started) return;
    _started = true;
    final diagnostics = DiagnosticsService.instance;

    // Backfill oldest-first so the buffer reads chronologically.
    try {
      final recent = await _pb.getAppLogs(limit: backfill);
      for (final record in recent.reversed) {
        diagnostics.ingestServerLog(record, notify: false);
      }
      if (recent.isNotEmpty) {
        diagnostics.info('pocketbase',
            'Loaded ${recent.length} server-side log record(s)');
      }
    } catch (e) {
      diagnostics.warn('pocketbase', 'Server log backfill failed', error: e);
    }

    await _subscribe();
  }

  /// Opens the realtime stream. Retries with backoff: a PocketBase restart
  /// (self-heal loop) silently drops the stream, and it must come back on its
  /// own instead of leaving the Logs tab frozen until the app is relaunched.
  Future<void> _subscribe({int attempt = 1}) async {
    if (!_started) return;
    try {
      _unsubscribe?.call();
      _unsubscribe = await _pb.subscribeAppLogs(
        DiagnosticsService.instance.ingestServerLog,
        onDisconnect: () => _onDropped(null),
      );
      _retryAttempt = 0;
      DiagnosticsService.instance.info(
          'pocketbase', 'Server log realtime subscription open');
    } catch (e) {
      DiagnosticsService.instance.warn(
        'pocketbase',
        'Server log subscription failed (attempt $attempt): '
        'app_logs realtime stream could not be opened. '
        'Check that PocketBase is running on 127.0.0.1 and that the app_logs collection exists.',
        error: e,
      );
      _scheduleRetry();
    }
  }

  void _onDropped(Object? error) {
    DiagnosticsService.instance.warn(
      'pocketbase',
      'Server log realtime stream dropped; reconnecting. '
      'Usually means PocketBase restarted.',
      error: error,
    );
    _unsubscribe = null;
    _scheduleRetry();
  }

  /// Schedules ONE retry. Without the single-flight guard a failing stream
  /// re-armed a retry per disconnect event, and each retry subscribed again —
  /// an unbounded loop that ran the Dart heap to 3 GB (app Not Responding).
  void _scheduleRetry() {
    if (!_started || _retryPending) return;
    _retryPending = true;
    _retryAttempt = (_retryAttempt + 1).clamp(1, 10);
    final delay = Duration(seconds: (_retryAttempt * 3).clamp(3, 30));
    Future<void>.delayed(delay, () {
      _retryPending = false;
      _subscribe(attempt: _retryAttempt);
    });
  }

  void stop() {
    _unsubscribe?.call();
    _unsubscribe = null;
    _started = false;
    _retryPending = false;
    _retryAttempt = 0;
  }
}
