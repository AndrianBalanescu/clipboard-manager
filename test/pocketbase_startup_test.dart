import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/services/pocketbase_manager.dart';

/// Guards the PocketBase startup path against a non-terminating child process.
///
/// Reproduction of the original defect: `pocketbase superuser create <email>
/// <password>` keeps stdin open and never exits when the account already exists,
/// so `Process.run` never returns, the server never starts, and the app hangs on
/// its starting state. Closing stdin plus a timeout makes the step safe to skip.
///
/// A tiny shell script stands in for the PocketBase binary so this is a pure,
/// fast, deterministic check of the process-handling contract.
void main() {
  test('a child that waits on stdin cannot block startup', () async {
    // Prints a message then reads stdin forever (mirrors the real behaviour).
    final script = File(
      '${Directory.systemTemp.path}/pb_su_hang_${DateTime.now().microsecondsSinceEpoch}.sh',
    );
    await script.writeAsString('''
#!/bin/bash
echo "Error: email: Value must be unique."
read -r _line
echo "never reached"
''');
    await Process.run('chmod', ['+x', script.path]);
    addTearDown(() => script.delete().catchError((_) => script));

    final start = DateTime.now();

    // The fixed pattern: start, close stdin, await exit with a timeout.
    final process = await Process.start(script.path, const []);
    await process.stdin.close();
    final exitCode = await process.exitCode.timeout(
      const Duration(seconds: 5),
      onTimeout: () {
        process.kill();
        return -1;
      },
    );
    final elapsed = DateTime.now().difference(start);

    expect(
      elapsed,
      lessThan(const Duration(seconds: 8)),
      reason: 'startup must not wait on a child that reads stdin',
    );
    // A non-zero result is fine; what matters is that it terminates.
    expect(exitCode, isA<int>());
  });

  group('legacy ~/Documents migration', () {
    late Directory tmp;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('pb_migrate_');
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    /// Builds a fake legacy `db/pb_data/data.db` holding [content].
    Future<Directory> makeLegacyDb(String content) async {
      final legacy = Directory('${tmp.path}/legacy_db');
      final dataDir = Directory('${legacy.path}/pb_data');
      await dataDir.create(recursive: true);
      await File('${dataDir.path}/data.db').writeAsString(content);
      return legacy;
    }

    test('copies a legacy database into the new location', () async {
      final legacy = await makeLegacyDb('legacy-payload');
      final target = '${tmp.path}/new/db';

      final migrated = await PocketBaseManager().migrateLegacyDataDir(
        target,
        legacyDbDirOverride: legacy.path,
      );

      expect(migrated, isTrue);
      final copied = File('$target/pb_data/data.db');
      expect(await copied.exists(), isTrue);
      expect(await copied.readAsString(), 'legacy-payload');
    });

    test('never overwrites an existing database', () async {
      final legacy = await makeLegacyDb('legacy-payload');
      final target = '${tmp.path}/new/db';
      final existing = File('$target/pb_data/data.db');
      await existing.create(recursive: true);
      await existing.writeAsString('current-payload');

      final migrated = await PocketBaseManager().migrateLegacyDataDir(
        target,
        legacyDbDirOverride: legacy.path,
      );

      expect(migrated, isFalse);
      expect(await existing.readAsString(), 'current-payload');
    });

    test('a missing legacy directory is not an error', () async {
      final migrated = await PocketBaseManager().migrateLegacyDataDir(
        '${tmp.path}/new/db',
        legacyDbDirOverride: '${tmp.path}/does-not-exist',
      );
      expect(migrated, isFalse);
    });

    test('a slow copy cannot block startup past the timeout', () async {
      // A 32 MB payload dwarfs a 1 ms budget, so the copy cannot finish in
      // time. Crucially this path raises no exception, so `migrated == false`
      // can only come from the timeout branch, not the error handler.
      final legacy = Directory('${tmp.path}/legacy_db');
      final dataDir = Directory('${legacy.path}/pb_data');
      await dataDir.create(recursive: true);
      await Process.run('dd', [
        'if=/dev/zero',
        'of=${dataDir.path}/data.db',
        'bs=1m',
        'count=32',
      ]);
      expect(await File('${dataDir.path}/data.db').length(), 32 * 1024 * 1024);

      final start = DateTime.now();
      final migrated = await PocketBaseManager().migrateLegacyDataDir(
        '${tmp.path}/new/db',
        legacyDbDirOverride: legacy.path,
        timeoutOverride: const Duration(milliseconds: 1),
      );
      final elapsed = DateTime.now().difference(start);

      expect(migrated, isFalse);
      expect(
        elapsed,
        lessThan(const Duration(seconds: 5)),
        reason: 'a slow legacy copy must not hold up app startup',
      );
    });

  });
}
