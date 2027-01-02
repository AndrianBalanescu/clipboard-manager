import 'dart:io';
import 'dart:async';
import 'dart:math';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;

/// Manages the PocketBase server process lifecycle
/// Handles starting, stopping, and checking if PocketBase is running
/// Enforces single instance and bundles migrations/hooks
class PocketBaseManager {
  /// Preferred port. Not a hard requirement: if another PocketBase (or any
  /// process) already listens here, the app picks a free port instead of
  /// refusing to run. On the homelab an unrelated PocketBase held *:8099, so
  /// the app connected to a foreign database and every query 404'd with
  /// "Missing collection context".
  static const String _defaultPort = '8099';

  /// Port this instance actually serves on. Starts at [_defaultPort] and moves
  /// to a free port when that one is taken by a process that is not ours.
  String _activePort = _defaultPort;
  // Default admin email; can be overridden via PB_SUPERUSER_EMAIL env var.
  // No hardcoded password - generated randomly on first boot and stored in .pb_admin_pass
  static const String _defaultAdminEmail = 'admin@clipboard.local';

  Process? _process;
  bool _isRunning = false;
  bool _weStartedServer = false; // Track if we started the server
  Timer? _watchdogTimer;
  int _watchdogRestartAttempts = 0;
  static const int _maxWatchdogRestarts = 5;
  String? _pocketBasePath;
  String? _dataDir;
  String? _migrationsDir;
  String? _hooksDir;

  /// Check if PocketBase server is already running on the default port.
  ///
  /// The probe socket must be `destroy()`ed, not `close()`d: on macOS a
  /// closed-but-lingering Dart socket keeps its fd occupied, and this runs on
  /// the 30s watchdog + 45s health loop. Leaked fds hit the 256 launchd
  /// default and the app starts failing every request with
  /// "Too many open files (errno = 24)".
  Future<bool> isServerRunning({String? port}) async {
    final checkPort = port ?? _activePort;
    Socket? socket;
    try {
      socket = await Socket.connect('127.0.0.1', int.parse(checkPort),
          timeout: const Duration(seconds: 1));
      return true;
    } catch (e) {
      return false;
    } finally {
      socket?.destroy();
    }
  }

  /// Return true only when the PocketBase process listening on the app port
  /// advertises this manager's data directory. A TCP health check alone cannot
  /// distinguish the sandboxed installed app from a non-sandboxed dev build.
  Future<bool> _serverUsesDataDir(String dataDir) async {
    if (!Platform.isMacOS && !Platform.isLinux) return false;
    try {
      // NOTE: `-iTCP:127.0.0.1:PORT` is rejected by lsof on BOTH macOS (4.91)
      // and Linux (4.99) with "unacceptable port specification", which made
      // this ownership check silently return false forever. `-i:PORT` is the
      // portable form. A listener on *:PORT matches too, and the `ps` check
      // below still requires `--dir=<our data dir>` before we claim it.
      final listeners = await Process.run(
        'lsof',
        ['-nP', '-t', '-i:$_activePort', '-sTCP:LISTEN'],
      );
      if (listeners.exitCode != 0) return false;

      for (final pid in listeners.stdout
          .toString()
          .split('\n')
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)) {
        final process = await Process.run('ps', ['-p', pid, '-o', 'command=']);
        final command = process.stdout.toString();
        if (process.exitCode == 0 &&
            command.contains('pocketbase') &&
            command.contains('--dir=$dataDir')) {
          return true;
        }
      }
    } catch (e) {
      print('⚠️ Could not verify PocketBase data directory: $e');
    }
    return false;
  }

  /// Writes the port this process actually serves on so the client (and the
  /// Settings engine, a separate isolate) can connect to it. Called on every
  /// successful start AND on adoption: a server adopted from an earlier run may
  /// already be on a fallback port, and a stale file would point at the wrong
  /// one.
  Future<void> _persistPort() async {
    final dataDir = _dataDir;
    if (dataDir == null) return;
    try {
      final portFile = File(path.join(path.dirname(dataDir), '.pb_port'));
      await portFile.writeAsString(_activePort);
    } catch (e) {
      print('⚠️ Could not persist PocketBase port: $e');
    }
  }

  /// Finds a free loopback port to serve on when the preferred one is taken.
  Future<String?> _findFreePort() async {
    for (var candidate = 18099; candidate < 18150; candidate++) {
      try {
        final socket = await ServerSocket.bind(
            InternetAddress.loopbackIPv4, candidate,
            shared: false);
        await socket.close();
        return '$candidate';
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  /// Detect system architecture (arm64 or amd64)
  Future<String> _detectArchitecture() async {
    try {
      if (Platform.isWindows) {
        // On Windows, check PROCESSOR_ARCHITECTURE environment variable
        final arch =
            Platform.environment['PROCESSOR_ARCHITECTURE']?.toLowerCase() ?? '';
        if (arch.contains('arm64') || arch.contains('arm')) {
          return 'arm64';
        }
        return 'amd64';
      } else {
        // On Unix-like systems, use uname -m
        final result = await Process.run('uname', ['-m']);
        final arch = result.stdout.toString().trim().toLowerCase();
        if (arch.contains('arm64') || arch.contains('aarch64')) {
          return 'arm64';
        }
        return 'amd64';
      }
    } catch (e) {
      // Fallback to amd64 if detection fails
      print('⚠️ Could not detect architecture, defaulting to amd64: $e');
      return 'amd64';
    }
  }

  /// Get the platform-specific binary name
  Future<String> _getBundledBinaryName() async {
    final arch = await _detectArchitecture();

    if (Platform.isWindows) {
      return 'pocketbase_windows_$arch.exe';
    } else if (Platform.isLinux) {
      return 'pocketbase_linux_$arch';
    } else if (Platform.isMacOS) {
      return 'pocketbase_darwin_$arch';
    }
    // Fallback
    return 'pocketbase_linux_amd64';
  }

  /// Extract bundled PocketBase binary from assets to a directory
  /// Uses Application Support on macOS (sandbox-friendly) or temp directory on other platforms
  Future<String?> _extractBundledBinary() async {
    try {
      final binaryName = await _getBundledBinaryName();
      final assetPath = 'assets/pocketbase/$binaryName';

      // Load binary from assets
      final ByteData data = await rootBundle.load(assetPath);

      Directory extractDir;
      if (Platform.isMacOS || Platform.isLinux) {
        final appSupportDir = await getApplicationSupportDirectory();
        extractDir = Directory(path.join(appSupportDir.path, 'pocketbase'));
      } else {
        extractDir = await getTemporaryDirectory();
      }

      // Ensure directory exists
      if (!await extractDir.exists()) {
        await extractDir.create(recursive: true);
      }

      final binaryFile = File(path.join(extractDir.path, binaryName));

      // Write to a scratch name and rename into place. Writing the destination
      // directly fails with "Text file busy" (errno 26) whenever an earlier
      // copy of the binary is still running — observed on Linux, where the
      // same /tmp path was shared by consecutive runs, so the app could not
      // extract its server and started with no backend at all. rename() over a
      // running executable is allowed on Unix (the old inode stays alive for
      // the running process), so this also self-heals a stale extraction.
      final staging = File('${binaryFile.path}.$pid.new');
      await staging.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
      if (!Platform.isWindows) {
        await Process.run('chmod', ['+x', staging.path]);
      }
      try {
        await staging.rename(binaryFile.path);
      } catch (e) {
        // Fall back to an in-place write when rename is not permitted.
        print('⚠️ Atomic rename of PocketBase binary failed ($e); '
            'writing in place');
        await binaryFile.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
        try {
          await staging.delete();
        } catch (_) {}
      }

      // Set executable permission on Unix-like systems
      if (!Platform.isWindows) {
        await Process.run('chmod', ['+x', binaryFile.path]);

        // On macOS, remove quarantine attribute if present (allows execution)
        if (Platform.isMacOS) {
          try {
            await Process.run(
                'xattr', ['-d', 'com.apple.quarantine', binaryFile.path]);
          } catch (e) {
            // Ignore if xattr fails (attribute might not exist)
          }
        }
      }

      print('✅ Extracted bundled PocketBase binary: ${binaryFile.path}');
      return binaryFile.path;
    } catch (e) {
      print('⚠️ Could not extract bundled binary: $e');
      return null;
    }
  }

  /// Get the path to PocketBase binary in app bundle (for production)
  Future<String?> _getBundledBinaryPath() async {
    if (!Platform.isMacOS) {
      return null;
    }

    try {
      // Get the app bundle path
      // On macOS, the app runs from Contents/MacOS, so we go up to find Resources
      final executablePath = Platform.resolvedExecutable;
      final executableFile = File(executablePath);
      final executableDir = executableFile.parent;

      // Navigate to app bundle: executable is in Contents/MacOS, Resources is in Contents/Resources
      final bundleResources =
          Directory(path.join(executableDir.parent.path, 'Resources'));

      print('🔍 Checking for bundled PocketBase binary...');
      print('   Executable path: $executablePath');
      print('   Bundle resources dir: ${bundleResources.path}');
      print('   Bundle resources exists: ${await bundleResources.exists()}');

      final bundledBinary = File(path.join(bundleResources.path, 'pocketbase'));
      print('   Bundled binary path: ${bundledBinary.path}');
      print('   Bundled binary exists: ${await bundledBinary.exists()}');

      if (await bundledBinary.exists()) {
        // Check if it's executable
        if (Platform.isMacOS || Platform.isLinux) {
          try {
            final result =
                await Process.run('test', ['-x', bundledBinary.path]);
            final isExecutable = result.exitCode == 0;
            print('   Binary is executable: $isExecutable');
            if (!isExecutable) {
              print('   ⚠️ Binary exists but is not executable, will fix...');
            }
          } catch (e) {
            print('   ⚠️ Could not check executable status: $e');
          }
        }

        print('✅ Found PocketBase in app bundle: ${bundledBinary.path}');
        return bundledBinary.path;
      } else {
        print('⚠️ PocketBase binary not found in app bundle');
        print('   The bundling script may not have run during the build.');
        print('   Run macos/bundle_pocketbase.sh, or install it so it is not '
            'needed: brew install pocketbase');
      }
    } catch (e, stackTrace) {
      print('⚠️ Error checking bundle path: $e');
      print('   Stack: $stackTrace');
    }

    return null;
  }

  /// Get the path to the PocketBase binary
  /// PRIORITY: App bundle (production) > System installation (dev) > Extracted from assets
  Future<String?> _findPocketBaseBinary() async {
    // FIRST: Check app bundle (for production builds with sandbox)
    final bundledPath = await _getBundledBinaryPath();
    if (bundledPath != null && await File(bundledPath).exists()) {
      return bundledPath;
    }

    // SECOND: Check if pocketbase is in PATH (for development)
    try {
      final result = await Process.run('which', ['pocketbase']);
      if (result.exitCode == 0 && result.stdout.toString().trim().isNotEmpty) {
        final path = result.stdout.toString().trim();
        print('ℹ️ Using system PocketBase: $path');
        return path;
      }
    } catch (e) {
      // which command not available or pocketbase not found
    }

    // THIRD: Check common installation locations
    final commonPaths = [
      '/usr/local/bin/pocketbase',
      '/opt/homebrew/bin/pocketbase',
      '/usr/bin/pocketbase',
    ];

    for (final commonPath in commonPaths) {
      final file = File(commonPath);
      if (await file.exists()) {
        print('ℹ️ Using system PocketBase: $commonPath');
        return commonPath;
      }
    }

    // LAST RESORT: Extract from assets (fallback)
    print('⚠️ System PocketBase not found, extracting from assets...');
    final extractedPath = await _extractBundledBinary();
    if (extractedPath != null && await File(extractedPath).exists()) {
      return extractedPath;
    }

    return null;
  }

  /// Copy directory recursively, skipping any top-level entry whose basename
  /// is in [excludeBasenames].
  Future<void> _copyDirectory(
    Directory source,
    Directory destination, {
    Set<String>? excludeBasenames,
  }) async {
    if (!await source.exists()) {
      return;
    }

    await destination.create(recursive: true);

    // Defensive: a sandbox or permissions change can deny a listing (or a single
    // file) even when `exists()` succeeded. A denied source must skip, never
    // abort startup with an unhandled exception.
    try {
      await for (final entity in source.list(recursive: false)) {
        final name = path.basename(entity.path);
        if (excludeBasenames != null && excludeBasenames.contains(name)) {
          continue;
        }
        final target = path.join(destination.path, name);
        try {
          if (entity is Directory) {
            await _copyDirectory(entity, Directory(target));
          } else if (entity is File) {
            await entity.copy(target);
          }
        } on FileSystemException catch (e) {
          print('⚠️ Skipped ${entity.path}: ${e.osError?.message ?? e}');
        }
      }
    } on FileSystemException catch (e) {
      print('⚠️ Could not read ${source.path}: ${e.osError?.message ?? e}');
    }
  }

  /// Directories to search for a canonical `db/`, most trustworthy first.
  ///
  /// The checkout comes first so edits to `db/pb_hooks` take effect on the next
  /// app start. The bundled copy is last: it only wins where the checkout cannot
  /// be read, which is the sandboxed Release case.
  List<String> _dbSearchRoots() {
    final exeDir = File(Platform.resolvedExecutable).parent;
    final roots = <String>[];

    // 1. Walk up from the executable (development builds under build/). The
    //    exact depth varies with configuration, so stop at the first hit.
    Directory? dir = exeDir;
    for (var depth = 0; depth < 10 && dir != null; depth++) {
      roots.add(dir.path);
      final parent = dir.parent;
      if (parent.path == dir.path) break; // reached the filesystem root
      dir = parent;
    }

    // 2. The working directory, which covers `flutter run`.
    roots.add(Directory.current.path);

    // 3. Bundled next to the app resources, copied in by the build phase. This
    //    is the only readable option for a sandboxed Release process.
    roots.add(path.join(exeDir.parent.path, 'Resources'));
    return roots;
  }

  /// True when [dbDir] holds migrations or hooks that can actually be read.
  ///
  /// Existence is not enough: a sandboxed process is denied listing the checkout
  /// it was built from, yet `exists()` still reports true there. Probing with a
  /// real read rejects such a directory so the search continues to the bundle.
  Future<bool> _isReadableDbDir(Directory dbDir) async {
    try {
      for (final sub in const ['pb_migrations', 'pb_hooks']) {
        final subDir = Directory(path.join(dbDir.path, sub));
        if (await subDir.exists()) {
          await subDir
              .list()
              .take(1)
              .toList(); // forces the denied read to fail
          return true;
        }
      }
    } on FileSystemException {
      return false;
    }
    return false;
  }

  /// Source directory holding the canonical migrations and hooks.
  ///
  /// Resolved from the executable, never from `Directory.current` alone:
  /// launched from Finder the working directory is `/`.
  Future<Directory?> _resolveRepoDbDir() async {
    for (final root in _dbSearchRoots()) {
      final dbDir = Directory(path.join(root, 'db'));
      if (await _isReadableDbDir(dbDir)) {
        return dbDir;
      }
    }
    return null;
  }

  /// Bundle migrations and hooks from source to app bundle location
  Future<void> _bundleMigrationsAndHooks(String targetDir) async {
    final sourceDbDir = await _resolveRepoDbDir();
    final sourceMigrations = sourceDbDir == null
        ? null
        : Directory(path.join(sourceDbDir.path, 'pb_migrations'));
    final sourceHooks = sourceDbDir == null
        ? null
        : Directory(path.join(sourceDbDir.path, 'pb_hooks'));

    final targetMigrations = Directory(path.join(targetDir, 'pb_migrations'));
    final targetHooks = Directory(path.join(targetDir, 'pb_hooks'));

    if (sourceDbDir == null) {
      // Loud, because silently skipping this is how the running server ended up
      // out of sync with the repository.
      print('❌ Could not locate the repository db/ directory for bundling.');
      print('   Searched from executable: ${Platform.resolvedExecutable}');
      print('   Searched from cwd: ${Directory.current.path}');
      print('   The server will run the runtime copies, which may be stale.');
    } else {
      print('📦 Bundling from: ${sourceDbDir.path}');
    }

    // Copy migrations if source exists
    if (sourceMigrations != null && await sourceMigrations.exists()) {
      print('📦 Bundling migrations from source...');
      await _copyDirectory(sourceMigrations, targetMigrations);
    } else {
      // Create empty directory if source doesn't exist
      await targetMigrations.create(recursive: true);
    }

    // Copy hooks if source exists
    if (sourceHooks != null && await sourceHooks.exists()) {
      print('📦 Bundling hooks from source...');
      await _copyDirectory(sourceHooks, targetHooks);
    } else {
      // Create empty directory if source doesn't exist
      await targetHooks.create(recursive: true);
    }
  }

  /// Initialize the manager with paths and bundle migrations/hooks
  Future<void> initialize() async {
    _pocketBasePath = await _findPocketBaseBinary();

    // App-private data belongs in Application Support, never in ~/Documents.
    // ~/Documents is TCC-gated (kTCCServiceSystemPolicyDocumentsFolder): a
    // LaunchServices launch from Finder or the Dock must be granted access by
    // the user, and every rebuild changes the ad-hoc code signature so an old
    // grant stops matching. The first copyfile() into that folder then blocks
    // inside the chmod syscall waiting on a prompt, and PocketBase never starts.
    // A terminal launch was unaffected because the terminal process already
    // holds the grant, which is why this only reproduced from Finder.
    final appSupportDir = await getApplicationSupportDirectory();
    final appDataDir = path.join(appSupportDir.path, 'db');
    await migrateLegacyDataDir(appDataDir);
    // A sandboxed build resolves Application Support to ~/Library/Containers/...
    // while a non-sandboxed build writes to ~/Library/Application Support/...
    // Switching between Debug and Release therefore lands on an empty database
    // even though the other copy still holds the full history. Adopt whichever
    // sibling has data before creating a fresh database here.
    await adoptSiblingDataDir(appDataDir);
    _dataDir = path.join(appDataDir, 'pb_data');

    // Bundle migrations and hooks to app data directory
    await _bundleMigrationsAndHooks(appDataDir);
    _migrationsDir = path.join(appDataDir, 'pb_migrations');
    _hooksDir = path.join(appDataDir, 'pb_hooks');

    // Ensure data directory exists
    final dataDirFile = Directory(_dataDir!);
    if (!await dataDirFile.exists()) {
      await dataDirFile.create(recursive: true);
    }
  }

  /// Timeout budget for the one-time legacy migration.
  static const Duration legacyMigrationTimeout = Duration(seconds: 10);

  /// One-time move of databases created by builds that stored data under
  /// `~/Documents/clipboard_app/db`. Runs only when the new location has no
  /// database yet, so it never overwrites newer data.
  ///
  /// [legacyDbDirOverride] and [timeoutOverride] exist for tests only.
  Future<bool> migrateLegacyDataDir(
    String newAppDataDir, {
    String? legacyDbDirOverride,
    Duration? timeoutOverride,
  }) async {
    try {
      final newDb = File(path.join(newAppDataDir, 'pb_data', 'data.db'));
      if (await newDb.exists()) {
        return false; // already migrated or fresh install
      }

      final legacyDirPath = legacyDbDirOverride ??
          (Platform.isMacOS || Platform.isLinux
              ? path.join(
                  Platform.environment['HOME'] ?? '',
                  'Documents',
                  'clipboard_app',
                  'db',
                )
              : null);
      if (legacyDirPath == null) return false;
      final legacyDir = Directory(legacyDirPath);

      final legacyData = Directory(path.join(legacyDir.path, 'pb_data'));
      if (!await legacyData.exists()) return false;

      print('📦 Migrating existing database out of ~/Documents (TCC-gated)...');
      // Bounded: a TCC prompt or a file held open by an older PocketBase
      // instance must never block startup the way the original in-place copy
      // did. Timing out leaves the app with a fresh database instead of hanging.
      var migrated = true;
      await _copyDirectory(
        legacyData,
        Directory(path.join(newAppDataDir, 'pb_data')),
        excludeBasenames: const {'backups'},
      )
          .timeout(timeoutOverride ?? legacyMigrationTimeout, onTimeout: () {
        migrated = false;
        print('⚠️ Legacy database migration timed out; continuing with the new '
            'location. Old data remains in ~/Documents/clipboard_app/db/pb_data '
            'and can be copied over once the folder is accessible.');
      });
      if (migrated) {
        print('✅ Existing database migrated to $newAppDataDir');
      }
      return migrated;
    } catch (e) {
      // A missing or unreadable legacy directory is not fatal: the app simply
      // starts with the new location. Migration is best-effort by design.
      print('⚠️ Could not migrate legacy database (continuing): $e');
      return false;
    }
  }

  /// Adopt (copy) the database from the sandbox/non-sandbox sibling location
  /// when this location has none yet.
  ///
  /// A sandboxed build (Release with app-sandbox entitlement) resolves
  /// Application Support into `~/Library/Containers/.../Data/Library/...`,
  /// while a non-sandboxed build uses `~/Library/Application Support/...`.
  /// The same physical "app data" therefore lives in two different trees, and
  /// switching build flavors made history appear to vanish. This copies the
  /// sibling's `pb_data` over when this side has no `data.db` yet — never the
  /// other way around, so the newer/active copy is never overwritten by an
  /// older one.
  Future<bool> adoptSiblingDataDir(
    String currentAppDataDir, {
    String? siblingAppDataDirOverride,
  }) async {
    try {
      final currentDb =
          File(path.join(currentAppDataDir, 'pb_data', 'data.db'));
      if (await currentDb.exists()) return false; // we already have data

      String? siblingDirPath = siblingAppDataDirOverride;
      if (siblingDirPath == null && Platform.isMacOS) {
        final home = Platform.environment['HOME'] ?? '';
        final segments = path.split(currentAppDataDir);
        final appSupportIdx = segments.indexOf('Application Support');
        if (appSupportIdx != -1 &&
            appSupportIdx > 1 &&
            segments.take(appSupportIdx).contains('Containers')) {
          // Sandboxed now: sibling is the plain Application Support tree
          // ~/Library/Application Support/<bundle>/db
          final bundleName = segments.last; // 'db'
          // segments: [..., 'Library', 'Containers', <bundle-id>, 'Data',
          //            'Library', 'Application Support', <bundleName>]
          // The bundle id sits right after 'Containers'.
          final containersIdx = segments.indexOf('Containers');
          if (containersIdx != -1 && containersIdx + 1 < segments.length) {
            final bundleId = segments[containersIdx + 1];
            siblingDirPath = path.join(
                home, 'Library', 'Application Support', bundleId, bundleName);
          }
        } else {
          // Non-sandboxed now: sibling is the sandboxed container tree
          // ~/Library/Containers/<bundle-id>/Data/Library/Application Support/<bundle>/db
          final bundleName = segments.last;
          final bundleId =
              segments.length >= 2 ? segments[segments.length - 2] : null;
          final bundleIdSafe =
              bundleName.isNotEmpty && bundleId != null ? bundleId : null;
          if (bundleIdSafe != null && bundleIdSafe.isNotEmpty) {
            siblingDirPath = path.join(
                home,
                'Library',
                'Containers',
                bundleIdSafe,
                'Data',
                'Library',
                'Application Support',
                bundleName,
                bundleName);
          }
        }
      }
      if (siblingDirPath == null) return false;

      final siblingData = Directory(path.join(siblingDirPath, 'pb_data'));
      if (!await siblingData.exists()) return false;

      // Only adopt when the sibling actually holds a database with content.
      final siblingDb = File(path.join(siblingData.path, 'data.db'));
      if (!await siblingDb.exists()) return false;

      print('📦 Found sibling database at ${siblingData.path}; adopting it '
          'into ${Directory(currentAppDataDir).path}...');
      await _copyDirectory(
        siblingData,
        Directory(path.join(currentAppDataDir, 'pb_data')),
        excludeBasenames: const {'backups'},
      );
      print('✅ Sibling database adopted — history restored.');
      return true;
    } catch (e) {
      print('⚠️ Could not adopt sibling database (continuing): $e');
      return false;
    }
  }

  /// Start the PocketBase server
  /// Returns true if started successfully, false otherwise
  /// Enforces single instance - will not start if another instance is running
  /// [maxRetries] - Maximum number of retry attempts (default: 1)
  Future<bool> startServer(
      {bool createSuperuser = true, int maxRetries = 1}) async {
    if (_isRunning) {
      print('⚠️ PocketBase is already running (this instance)');
      return true;
    }

    // SINGLE INSTANCE ENFORCEMENT: Check if server is already running
    if (await isServerRunning()) {
      // A port probe only proves that *some* PocketBase process is listening.
      // In particular, the sandboxed installed app and a non-sandboxed debug
      // build can resolve different Application Support databases while both
      // default to :8099. Treating the other build's listener as ours made the
      // installed app silently read the wrong clipboard history.
      final ownsListener = await _serverUsesDataDir(_dataDir!);
      if (ownsListener) {
        await _persistPort();
        print('✅ PocketBase server for $_dataDir is already running on '
            'port $_activePort');
        _isRunning = true;
        _weStartedServer = false;
        return true;
      }

      print('⚠️ Port $_activePort is occupied by PocketBase using another '
          'data directory; refusing to show an unrelated clipboard history.');
      // A foreign listener will not go away by itself, so waiting for the
      // port to free is 12s of dead time. Pick a free port immediately.
      final free = await _findFreePort();
      if (free == null) {
        print('⚠️ Could not start PocketBase for $_dataDir: port '
            '$_defaultPort is in use and no free port could be found.');
        return false;
      }
      print('ℹ️ Port $_activePort stayed busy; using free port $free instead.');
      _activePort = free;
    }

    if (_pocketBasePath == null) {
      await initialize();
    }

    if (_pocketBasePath == null || !await File(_pocketBasePath!).exists()) {
      print('❌ PocketBase binary not found.');
      print('   Searched path: $_pocketBasePath');
      print('   This should not happen - bundled binary extraction failed.');
      print('   Please report this issue.');

      // Try to provide helpful diagnostics
      if (Platform.isMacOS) {
        final executablePath = Platform.resolvedExecutable;
        print('   App executable: $executablePath');
        final bundleResources = Directory(
            path.join(File(executablePath).parent.parent.path, 'Resources'));
        print('   Expected bundle resources: ${bundleResources.path}');
        print('   Bundle resources exists: ${await bundleResources.exists()}');
        if (await bundleResources.exists()) {
          final bundledBinary =
              File(path.join(bundleResources.path, 'pocketbase'));
          print('   Bundled binary path: ${bundledBinary.path}');
          print('   Bundled binary exists: ${await bundledBinary.exists()}');
        }
      }
      return false;
    }

    try {
      // Create superuser if needed (only if database is new)
      if (createSuperuser) {
        try {
          // On first boot, generate a random per-install password and persist
          // it to a file so subsequent starts can reuse it.
          final passwordFile = File(path.join(_dataDir!, '.pb_admin_pass'));
          String adminPassword;
          if (await passwordFile.exists()) {
            adminPassword = (await passwordFile.readAsString()).trim();
          } else {
            final rand = Random.secure();
            const chars =
                'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
            adminPassword = String.fromCharCodes(
              Iterable.generate(
                  24, (_) => chars.codeUnitAt(rand.nextInt(chars.length))),
            );
            await passwordFile.writeAsString(adminPassword);
            // Restrict permissions to owner read/write (Unix only)
            if (Platform.isMacOS || Platform.isLinux) {
              try {
                await Process.run('chmod', ['600', passwordFile.path]);
              } catch (_) {}
            }
          }
          // `superuser upsert` is the robust primitive here: it creates the
          // account on a fresh database and, when it already exists, RESETS
          // the password to the value we just read/generated. That keeps the
          // on-disk .pb_admin_pass and the live superuser in sync — the old
          // `create` path left a stale password in place whenever the account
          // predated the file, so every later client auth failed with
          // "Failed to authenticate" and settings writes never persisted.
          final create = await Process.start(
            _pocketBasePath!,
            [
              'superuser',
              'upsert',
              _defaultAdminEmail,
              adminPassword,
            ],
            workingDirectory: _dataDir,
          );
          await create.stdin.close();
          final exitCode = await create.exitCode.timeout(
            const Duration(seconds: 10),
            onTimeout: () {
              print('ℹ️ Superuser upsert timed out; continuing startup');
              create.kill();
              return -1;
            },
          );
          if (exitCode == 0) {
            print('✅ Superuser ready: $_defaultAdminEmail');
          } else {
            // Not fatal (a live instance may already own the account), but it
            // means the client's cached password may not match — logged so it
            // is diagnosable instead of manifesting as silent save failures.
            print('⚠️ Superuser upsert failed (exit $exitCode); if settings '
                'fail to save, delete .pb_admin_pass and relaunch to '
                're-sync credentials.');
          }
        } catch (e) {
          // Superuser might already exist, that's okay
          print('ℹ️ Superuser creation skipped (may already exist)');
        }
      }

      // Start PocketBase server
      print('🚀 Starting PocketBase server...');
      print('   Binary: $_pocketBasePath');
      print('   Data dir: $_dataDir');
      print('   Migrations: $_migrationsDir');

      // Build command with custom http port, migrations, and hooks directories
      final args = [
        'serve',
        '--http=127.0.0.1:$_activePort',
        '--migrationsDir=$_migrationsDir',
        '--dir=$_dataDir',
      ];

      // Add hooks directory if it exists
      if (_hooksDir != null && await Directory(_hooksDir!).exists()) {
        args.add('--hooksDir=$_hooksDir');
        // Disable hooks hot-reload: the file watcher fires spurious
        // "changed" events even when no file changed (mtime unchanged),
        // and each restart can terminate the server for good — this
        // silently killed capture 4+ times on 2026-11-12. Hook changes
        // now require a manual app/server restart instead.
        args.add('--hooksWatch=false');
      }

      // Check if binary is executable
      if (Platform.isMacOS || Platform.isLinux) {
        try {
          final result = await Process.run('test', ['-x', _pocketBasePath!]);
          if (result.exitCode != 0) {
            print('⚠️ Binary is not executable, attempting to fix...');
            await Process.run(
              'chmod',
              ['+x', _pocketBasePath!],
            ).timeout(const Duration(seconds: 5), onTimeout: () {
              print('⚠️ chmod timed out; continuing');
              return ProcessResult(0, -1, '', '');
            });
          }
        } catch (e) {
          print('⚠️ Could not check executable permissions: $e');
        }
      }

      print('   Starting process: $_pocketBasePath ${args.join(" ")}');
      _process = await Process.start(
        _pocketBasePath!,
        args,
        mode: ProcessStartMode.detached,
      );

      // Wait and check if server started successfully (with retries)
      bool serverStarted = false;
      for (int i = 0; i < 5; i++) {
        await Future.delayed(const Duration(seconds: 1));
        if (await isServerRunning()) {
          serverStarted = true;
          break;
        }
        print('   Waiting for server to start... (${i + 1}/5)');
      }

      if (serverStarted) {
        _isRunning = true;
        _weStartedServer = true; // Mark that we started it
        _watchdogRestartAttempts = 0;
        _startWatchdog();
        // Record the port we actually bound so the Flutter client and the
        // Settings engine (a separate isolate) connect to the same server.
        await _persistPort();
        print('✅ PocketBase server started successfully');
        print('   Admin UI: http://127.0.0.1:$_activePort/_/');
        print('   API: http://127.0.0.1:$_activePort/api/');
        return true;
      } else {
        print('❌ PocketBase server failed to start after 5 seconds');
        final exitCode = await _process?.exitCode ?? "unknown";
        print('   Process exit code: $exitCode');

        // Clean up failed process
        await stopServer();

        // Retry if we have retries left
        if (maxRetries > 0) {
          print('🔄 Retrying PocketBase startup... ($maxRetries retries left)');
          await Future.delayed(const Duration(seconds: 1));
          return await startServer(
              createSuperuser: createSuperuser, maxRetries: maxRetries - 1);
        }

        return false;
      }
    } catch (e, stackTrace) {
      print('❌ Error starting PocketBase: $e');
      print('   Stack trace: $stackTrace');
      _isRunning = false;
      return false;
    }
  }

  /// Stop the PocketBase server
  /// ONLY stops if we started it (ONLY ON QUIT behavior)
  Future<void> stopServer() async {
    _stopWatchdog();
    // ONLY ON QUIT: Only stop if we started the server
    if (!_weStartedServer) {
      return; // Don't stop if we didn't start it
    }

    if (!_isRunning && _process == null) {
      return;
    }

    try {
      if (_process != null) {
        print('🛑 Stopping PocketBase server...');
        _process!.kill();
        await _process!.exitCode.timeout(
          const Duration(seconds: 5),
          onTimeout: () {
            print('⚠️ Process did not exit gracefully, forcing termination');
            _process!.kill(ProcessSignal.sigkill);
            return -1;
          },
        );
        _process = null;
      }
      _isRunning = false;
      _weStartedServer = false;
      print('✅ PocketBase server stopped');
    } catch (e) {
      print('⚠️ Error stopping PocketBase: $e');
      _isRunning = false;
      _weStartedServer = false;
    }
  }

  /// Get the current status
  bool get isRunning => _isRunning;

  /// Periodically probes the health endpoint and restarts the server if it
  /// died under us (crash, OOM, manual kill). "Always on" must survive the
  /// backend dying too, not just the login session. Bounded attempts with a
  /// reset on success prevent a permanent crash loop from burning CPU.
  void _startWatchdog() {
    _stopWatchdog();
    _watchdogTimer = Timer.periodic(const Duration(seconds: 30), (_) async {
      if (!_weStartedServer) {
        _stopWatchdog();
        return;
      }
      try {
        if (await isServerRunning()) {
          _watchdogRestartAttempts = 0;
          return;
        }
        if (_watchdogRestartAttempts >= _maxWatchdogRestarts) {
          print(
              '❌ PocketBase watchdog: giving up after $_maxWatchdogRestarts restart attempts');
          _stopWatchdog();
          return;
        }
        _watchdogRestartAttempts++;
        _isRunning = false;
        print(
            '🛡️ PocketBase watchdog: server down, restarting (attempt $_watchdogRestartAttempts/$_maxWatchdogRestarts)');
        await startServer(createSuperuser: false, maxRetries: 1);
      } catch (e) {
        print('⚠️ PocketBase watchdog error: $e');
      }
    });
  }

  void _stopWatchdog() {
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
  }

  /// Get the PocketBase binary path (if found)
  /// Superuser identity used for `superuser upsert` and client auth.
  static const String defaultAdminEmail = _defaultAdminEmail;

  /// True once [startServer] actually launched (or adopted) a live server for
  /// this process — i.e. the app is responsible for PocketBase being up.
  bool get isServing => _isRunning;

  /// Local port the embedded server listens on. Used by the health probe in
  /// main.dart so it does not have to duplicate the port constant.
  String get port => _activePort;

  /// Get the PocketBase binary path (if found)
  String? get pocketBasePath => _pocketBasePath;

  /// Get the data directory
  String? get dataDir => _dataDir;

  /// Get the migrations directory
  String? get migrationsDir => _migrationsDir;

  /// Get the hooks directory
  String? get hooksDir => _hooksDir;

  /// Check if we started the server (for lifecycle management)
  bool get weStartedServer => _weStartedServer;

  /// Clean up resources
  /// ONLY ON QUIT: Stops server only if we started it
  Future<void> dispose() async {
    await stopServer();
  }
}
