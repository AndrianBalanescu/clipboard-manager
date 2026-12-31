import 'package:clipboard_manager/services/diagnostics_service.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:clipboard_manager/services/server_log_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketbase/pocketbase.dart';

/// Fake PocketBase that serves a fixed set of hook-written log records and
/// hands back the realtime callback instead of opening a socket.
class _FakePocketBase extends PocketBaseService {
  _FakePocketBase(this.records);

  final List<Map<String, dynamic>> records;
  void Function(Map<String, dynamic> record)? onRecord;
  int subscribeCalls = 0;

  @override
  Future<List<Map<String, dynamic>>> getAppLogs({int limit = 100}) async =>
      List.of(records.take(limit));

  @override
  Future<UnsubscribeFunc> subscribeAppLogs(
    void Function(Map<String, dynamic> record) callback, {
    void Function()? onDisconnect,
  }) async {
    subscribeCalls++;
    onRecord = callback;
    return () async {};
  }
}

Map<String, dynamic> _record(
  String id, {
  String level = 'info',
  String tag = 'ai',
  String message = 'message',
  String details = '',
  String createdAt = '2026-10-04T21:28:00.010Z',
}) =>
    {
      'id': id,
      'level': level,
      'tag': tag,
      'message': message,
      'details': details,
      'created_at': createdAt,
    };

void main() {
  final diagnostics = DiagnosticsService.instance;

  setUp(diagnostics.clearAll);
  tearDown(diagnostics.clearAll);

  group('DiagnosticsService.ingestServerLog', () {
    test('maps levels and tags hook records as pb/<tag>', () {
      diagnostics.ingestServerLog(_record('a1', level: 'error', tag: 'ai', message: 'boom'));
      diagnostics.ingestServerLog(_record('a2', level: 'warn', tag: 'embedding', message: 'slow'));
      diagnostics.ingestServerLog(_record('a3', level: 'info', tag: 'prompt', message: 'ok'));
      diagnostics.ingestServerLog(_record('a4', level: 'nonsense', message: 'unknown'));

      expect(diagnostics.logs, hasLength(4));
      expect(diagnostics.logs[0].level, DiagLevel.error);
      expect(diagnostics.logs[0].tag, 'pb/ai');
      expect(diagnostics.logs[1].level, DiagLevel.warn);
      expect(diagnostics.logs[2].level, DiagLevel.info);
      expect(diagnostics.logs[3].level, DiagLevel.info);
      expect(diagnostics.errorLogCount, 1);
    });

    test('uses the record timestamp and keeps details as the error field', () {
      diagnostics.ingestServerLog(_record('t1', details: 'connection refused'));

      final entry = diagnostics.logs.single;
      expect(entry.timestamp.toIso8601String(), startsWith('2026-10-04T21:28:00'));
      expect(entry.error, 'connection refused');
    });

    test('deduplicates by record id so backfill and realtime cannot double', () {
      diagnostics.ingestServerLog(_record('dup'));
      diagnostics.ingestServerLog(_record('dup'));

      expect(diagnostics.logs, hasLength(1));
    });

    test('redacts secrets in hook messages and details', () {
      diagnostics.ingestServerLog(_record(
        's1',
        message: 'call with api_key = "abcdefghijklmnopqrstuvwx1234567890"',
        details: 'api_key = "abcdefghijklmnopqrstuvwx1234567890"',
      ));

      final entry = diagnostics.logs.single;
      expect(entry.message, isNot(contains('abcdefghijklmnopqrstuvwx1234567890')));
      expect(entry.error, isNot(contains('abcdefghijklmnopqrstuvwx1234567890')));
    });

    test('trims the buffer when hook logs accumulate', () {
      for (var i = 0; i < DiagnosticsService.maxLogEntries + 20; i++) {
        diagnostics.ingestServerLog(_record('x$i'), notify: false);
      }
      expect(diagnostics.logs.length, DiagnosticsService.maxLogEntries);
    });
  });

  group('ServerLogSync', () {
    test('backfills oldest-first and then ingests realtime records', () async {
      final pb = _FakePocketBase([
        _record('newest', message: 'second', createdAt: '2026-10-04T21:28:01.000Z'),
        _record('oldest', message: 'first', createdAt: '2026-10-04T21:28:00.000Z'),
      ]);

      final sync = ServerLogSync(pb);
      await sync.start();

      expect(pb.subscribeCalls, 1);
      expect(diagnostics.logs.map((l) => l.message), containsAll(['first', 'second']));
      // Backfill is reversed, so the older record is buffered first.
      expect(diagnostics.logs.where((l) => l.tag == 'pb/ai').first.message, 'first');

      // A live hook event arrives afterwards.
      pb.onRecord!(_record('live', message: 'from hook', level: 'error'));
      expect(diagnostics.logs.last.message, 'from hook');
      expect(diagnostics.errorLogCount, 1);
    });

    test('start is idempotent', () async {
      final pb = _FakePocketBase([_record('only')]);
      final sync = ServerLogSync(pb);

      await sync.start();
      await sync.start();

      expect(pb.subscribeCalls, 1);
      expect(sync.isStarted, isTrue);
    });

    test('a failing backfill does not prevent the realtime subscription', () async {
      final pb = _FailingBackfillPocketBase();

      final sync = ServerLogSync(pb);
      await sync.start();

      expect(pb.subscribeCalls, 1);
      expect(
        diagnostics.logs.any(
            (l) => l.message.contains('Server log backfill failed')),
        isTrue,
      );
    });
  });
}

class _FailingBackfillPocketBase extends PocketBaseService {
  int subscribeCalls = 0;

  @override
  Future<List<Map<String, dynamic>>> getAppLogs({int limit = 100}) async =>
      throw StateError('collection missing');

  @override
  Future<UnsubscribeFunc> subscribeAppLogs(
    void Function(Map<String, dynamic> record) callback, {
    void Function()? onDisconnect,
  }) async {
    subscribeCalls++;
    return () async {};
  }
}
