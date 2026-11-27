import 'dart:async';
import 'dart:io';

import 'package:clipboard_manager/services/diagnostics_service.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

/// Real-PocketBase integration for the server-side log pipeline:
///
///   migration `app_logs` -> hooks load -> SDK read (`getAppLogs`) ->
///   record mapping -> in-app ingestion -> realtime subscription.
///
/// Everything else in the diagnostics suites runs against fakes; this is the
/// one that proves the schema, field names (`created_at`, `level`, `tag`,
/// ...) and the realtime callback match what PocketBase actually serves.
void main() {
  String? findBinary() {
    if (!Platform.isMacOS) return null;
    final candidates = [
      'assets/pocketbase/pocketbase_darwin_arm64',
      'assets/pocketbase/pocketbase_darwin_amd64',
      'build/macos/Build/Products/Debug/clipboard_manager.app/'
          'Contents/Resources/pocketbase',
    ];
    for (final candidate in candidates) {
      final file = File(candidate);
      if (file.existsSync()) return file.absolute.path;
    }
    return null;
  }

  test(
    'reads, maps, ingests and streams app_logs from a real PocketBase',
    timeout: const Timeout(Duration(seconds: 120)),
    () async {
      final binary = findBinary();
      if (binary == null) {
        markTestSkipped('PocketBase binary not available on this platform');
        return;
      }

      final scratch = await Directory.systemTemp.createTemp('app_logs_it_');
      final dataDir = Directory('${scratch.path}/db')..createSync(recursive: true);
      final migrations = Directory('db/pb_migrations').absolute.path;
      final hooks = Directory('db/pb_hooks').absolute.path;

      Process? server;
      addTearDown(() async {
        server?.kill(ProcessSignal.sigkill);
        try {
          await scratch.delete(recursive: true);
        } catch (_) {
          // Best-effort cleanup; a leftover temp dir must not fail the test.
        }
      });

      // 1. Apply the migrations (creates app_logs).
      final migrate = await Process.run(binary, [
        'migrate',
        'up',
        '--dir=${dataDir.path}',
        '--migrationsDir=$migrations',
      ]);
      expect(migrate.exitCode, 0,
          reason: 'migrate failed: ${migrate.stdout}\n${migrate.stderr}');

      // 2. Superuser (read/write rules are open, but the client tries to auth).
      await Process.run(binary, [
        'superuser',
        'upsert',
        'integration@example.test',
        'integration-password-1',
        '--dir=${dataDir.path}',
      ]);

      // 3. Serve on a free port with the project hooks (a hook syntax error
      //    would make the health check below fail).
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();

      server = await Process.start(binary, [
        'serve',
        '--http=127.0.0.1:$port',
        '--dir=${dataDir.path}',
        '--migrationsDir=$migrations',
        '--hooksDir=$hooks',
      ]);

      final base = 'http://127.0.0.1:$port';
      var healthy = false;
      for (var i = 0; i < 60 && !healthy; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        try {
          final res = await http.get(Uri.parse('$base/api/health'));
          healthy = res.statusCode == 200;
        } catch (_) {
          // Not up yet.
        }
      }
      expect(healthy, isTrue, reason: 'PocketBase never became healthy');

      // 4. Point the real service at it.
      final service = PocketBaseService();
      await service.initialize(url: base);

      // 5. Write a record the way the hooks do (logServerEvent).
      await service.client.collection('app_logs').create(body: {
        'level': 'error',
        'tag': 'ai',
        'message': 'POST http://127.0.0.1:9/v1/chat/completions failed',
        'details': 'connection refused',
      });

      final mapped = await service.getAppLogs(limit: 10);
      expect(mapped, isNotEmpty, reason: 'getAppLogs returned nothing');
      final first = mapped.first;
      expect(first['level'], 'error');
      expect(first['tag'], 'ai');
      expect(first['message'], contains('chat/completions'));
      expect(first['details'], 'connection refused');
      expect(first['id'], isNotEmpty);
      expect(first['created_at'], isNotEmpty);

      // 6. Ingest into the in-app log buffer.
      final diagnostics = DiagnosticsService.instance;
      diagnostics.clearAll();
      diagnostics.ingestServerLog(first);
      final entry = diagnostics.logs.single;
      expect(entry.tag, 'pb/ai');
      expect(entry.level, DiagLevel.error);
      expect(entry.error, 'connection refused');
      diagnostics.clearAll();

      // 7. Realtime: a record created afterwards must reach the callback.
      final streamed = Completer<Map<String, dynamic>>();
      final unsubscribe = await service.subscribeAppLogs((record) {
        if (!streamed.isCompleted) streamed.complete(record);
      });
      addTearDown(unsubscribe);

      await service.client.collection('app_logs').create(body: {
        'level': 'warn',
        'tag': 'embedding',
        'message': 'realtime message from integration test',
        'details': '',
      });

      final record = await streamed.future
          .timeout(const Duration(seconds: 20), onTimeout: () => throw TimeoutException('realtime record never arrived'));
      expect(record['message'], 'realtime message from integration test');
      expect(record['level'], 'warn');

      // 8. And it flows into the Logs tab buffer with the pb/ prefix.
      diagnostics.ingestServerLog(record);
      expect(diagnostics.logs.single.tag, 'pb/embedding');
      expect(diagnostics.logs.single.level, DiagLevel.warn);
    },
  );
}
