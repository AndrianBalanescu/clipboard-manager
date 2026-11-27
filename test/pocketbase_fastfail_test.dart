import 'dart:io';

import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Validates Root Cause A / "startup stalls on connection-refused" fix:
/// initialize() against a DEAD PocketBase port must return quickly (fast-fail)
/// instead of blocking app startup for the full retry ladder.
///
/// We bind a socket only to discover a free port, then close it so nothing is
/// listening — guaranteeing connection-refused without a live server.
void main() {
  test(
    'initialize() against a dead port fast-fails instead of stalling startup',
    () async {
      // Reserve a port, then free it: nothing will listen there.
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final deadPort = probe.port;
      await probe.close();
      final deadUrl = 'http://127.0.0.1:$deadPort';

      final service = PocketBaseService();
      final sw = Stopwatch()..start();
      // Must complete without throwing, and without the ~3x3s retry ladder.
      await service.initialize(url: deadUrl).timeout(
        const Duration(seconds: 4),
        onTimeout: () => throw StateError(
          'initialize() stalled on a dead port — fast-fail is broken',
        ),
      );
      sw.stop();

      // On connection-refused we break out of the retry loop immediately
      // (single ~3s attempt), so the whole call must finish well under 4s.
      expect(
        sw.elapsed,
        lessThan(const Duration(seconds: 4)),
        reason:
            'connection-refused must fast-fail; took ${sw.elapsedMilliseconds}ms',
      );
      // Not authenticated (server is dead) but service is initialized so the
      // app keeps working on public collection rules.
      expect(service.isAuthenticated, isFalse);
      expect(service.baseUrl, deadUrl);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );
}
