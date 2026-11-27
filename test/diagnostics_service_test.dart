import 'package:clipboard_manager/services/diagnostics_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  final service = DiagnosticsService.instance;

  setUp(service.clearAll);
  tearDown(service.clearAll);

  group('DiagnosticsService logging', () {
    test('records log entries with level, tag and message', () {
      service.info('models', 'fetched 3 models');
      service.error('net', 'boom', error: 'connection refused');

      expect(service.logs, hasLength(2));
      expect(service.logs.first.tag, 'models');
      expect(service.logs.first.level, DiagLevel.info);
      expect(service.logs.last.level, DiagLevel.error);
      expect(service.logs.last.tag, 'net');
      expect(service.logs.last.error, contains('connection refused'));
      expect(service.errorLogCount, 1);
    });

    test('trims the log buffer to the configured maximum', () {
      for (var i = 0; i < DiagnosticsService.maxLogEntries + 50; i++) {
        service.log(DiagLevel.debug, 'bench', 'entry $i', notify: false);
      }
      expect(service.logs.length, DiagnosticsService.maxLogEntries);
      expect(service.logs.last.message,
          'entry ${DiagnosticsService.maxLogEntries + 49}');
    });

    test('clearAll resets logs, network and counters', () {
      service.info('a', 'b');
      service.clearAll();

      expect(service.logs, isEmpty);
      expect(service.network, isEmpty);
      expect(service.totalRequests, 0);
      expect(service.failedRequests, 0);
    });
  });

  group('DiagnosticsService request tracking', () {
    test('records successful requests with status and latency', () async {
      final uri = Uri.parse('http://localhost:9/v1/models');
      final response = await service.trackRequest(
        'GET',
        uri,
        send: () async => http.Response('{"data":[]}', 200),
      );

      expect(response.statusCode, 200);
      expect(service.network, hasLength(1));
      final entry = service.network.first;
      expect(entry.method, 'GET');
      expect(entry.statusCode, 200);
      expect(entry.failed, isFalse);
      expect(entry.responseBytes, greaterThan(0));
      expect(service.totalRequests, 1);
      expect(service.inFlight, 0);
    });

    test('records failures, increments the counter and logs them', () async {
      final uri = Uri.parse('http://localhost:9/v1/models');
      final response = await service.trackRequest(
        'GET',
        uri,
        send: () async => http.Response('{"error":"nope"}', 404),
      );

      expect(response.statusCode, 404);
      final entry = service.network.first;
      expect(entry.statusCode, 404);
      expect(entry.failed, isTrue);
      expect(service.failedRequests, 1);
      expect(
        service.logs.any((l) => l.level == DiagLevel.error && l.tag == 'net'),
        isTrue,
      );
    });

    test('propagates transport errors while still recording the attempt',
        () async {
      final uri = Uri.parse('http://localhost:9/v1/models');
      await expectLater(
        service.trackRequest(
          'GET',
          uri,
          send: () async => throw StateError('connection refused'),
        ),
        throwsStateError,
      );

      expect(service.network, hasLength(1));
      expect(service.network.first.error, contains('connection refused'));
      expect(service.failedRequests, 1);
      expect(service.inFlight, 0);
    });

    test('tracks generic tasks and their durations', () async {
      final value = await service.trackTask('compute', () async => 42);
      expect(value, 42);
      expect(service.network.first.method, 'TASK');
      expect(service.network.first.url, 'compute');
    });
  });

  group('soft (expected-to-fail) requests', () {
    test('are recorded but never counted as failures or logged as errors',
        () async {
      await service.trackRequest(
        'GET',
        Uri.parse('http://127.0.0.1:11434/api/tags'),
        soft: true,
        send: () async => http.Response('nope', 404),
      );

      expect(service.network, hasLength(1));
      final entry = service.network.first;
      expect(entry.soft, isTrue);
      expect(entry.statusCode, 404);
      // Visible as a failure-like status, but not as a failure.
      expect(entry.isFailureLike, isTrue);
      expect(entry.failed, isFalse);
      expect(service.failedRequests, 0);
      expect(service.totalRequests, 1);
      expect(
        service.logs.any((l) => l.tag == 'net'),
        isFalse,
        reason: 'a probe miss must not write an error log',
      );
    });

    test('transport errors on probes stay out of the failure counter', () async {
      await expectLater(
        service.trackRequest(
          'GET',
          Uri.parse('http://127.0.0.1:1/v1/models'),
          soft: true,
          send: () async => throw StateError('connection refused'),
        ),
        throwsStateError,
      );

      expect(service.network, hasLength(1));
      expect(service.network.first.soft, isTrue);
      expect(service.network.first.error, isNotNull);
      expect(service.failedRequests, 0);
      expect(service.errorLogCount, 0);
    });
  });

  group('breakdowns', () {
    test('groups completed requests by status class and host', () async {
      await service.trackRequest('GET', Uri.parse('http://a.example/v1'),
          send: () async => http.Response('ok', 200));
      await service.trackRequest('GET', Uri.parse('http://b.example/v1'),
          send: () async => http.Response('boom', 500));

      final breakdown = service.statusBreakdown;
      expect(breakdown['2xx'], 1);
      expect(breakdown['5xx'], 1);
      expect(service.hostBreakdown.keys,
          containsAll(['a.example', 'b.example']));
    });
  });
}
