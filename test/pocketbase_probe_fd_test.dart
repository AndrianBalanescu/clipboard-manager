import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/services/pocketbase_manager.dart';

/// Guards `PocketBaseManager.isServerRunning()` against leaking one socket per
/// probe.
///
/// Reproduction of the original defect: the probe did `await socket.close()`,
/// which on macOS leaves the fd allocated (observed: +20 fds after 20 probes,
/// still held seconds later). `isServerRunning` runs on the 30s watchdog and
/// the 45s health loop, so over one process lifetime the fd table filled to
/// the launchd 256 cap and every request started failing with
/// `Too many open files (errno = 24)`.
Future<int> _openFdCount() async {
  if (!Platform.isMacOS && !Platform.isLinux) return -1;
  if (Platform.isLinux) {
    final entries = await Directory('/proc/self/fd').list().toList();
    return entries.length;
  }
  final result = await Process.run('lsof', ['-p', '$pid', '-nP']);
  // One line per fd plus the header.
  return result.stdout.toString().split('\n').where((l) => l.isNotEmpty).length;
}

void main() {
  test('isServerRunning() does not leak file descriptors across probes',
      () async {
    // A real listener so the probe takes the success path (connect + destroy),
    // which is the path that used to leak.
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    final accepted = <Socket>[];
    server.listen((socket) {
      accepted.add(socket);
      socket.destroy();
    });
    addTearDown(() async {
      for (final s in accepted) {
        s.destroy();
      }
      await server.close();
    });

    final manager = PocketBaseManager();

    // Warm up once so any one-time allocations settle before measuring.
    expect(await manager.isServerRunning(port: '$port'), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    final before = await _openFdCount();
    if (before < 0) return; // platform without fd introspection

    const probes = 25;
    for (var i = 0; i < probes; i++) {
      expect(await manager.isServerRunning(port: '$port'), isTrue);
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));

    final after = await _openFdCount();

    // A close()-leak would add ~probes descriptors. Allow a little slack for
    // unrelated async runtime allocation.
    expect(
      after - before,
      lessThan(5),
      reason:
          'each probe must release its fd; before=$before after=$after after $probes probes',
    );
  });
}
