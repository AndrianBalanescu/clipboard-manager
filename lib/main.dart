import 'dart:async';
import 'dart:io' show Directory, HttpClient, Platform, Process, ProcessInfo, pid;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'providers/clipboard_provider.dart';
import 'providers/view_provider.dart';
import 'models/dock_layout.dart';
import 'providers/custom_prompt_provider.dart';
import 'providers/settings_provider.dart';
import 'providers/snippet_provider.dart';
import 'providers/todo_provider.dart';
import 'services/pocketbase_service.dart';
import 'services/pocketbase_manager.dart';
import 'services/diagnostics_service.dart';
import 'services/server_log_sync.dart';
import 'services/clipboard_service.dart';
import 'services/notification_service.dart';
import 'services/shortcut_service.dart';
import 'screens/home_screen.dart';
import 'screens/settings_window.dart';
import 'screens/settings_window_content.dart';
import 'screens/smart_command_bar.dart';
import 'utils/theme.dart';

/// Keep the server-log mirrors alive for as long as the process runs (each
/// window engine owns one; without a root reference they could be collected
/// while the realtime subscription keeps running).
ServerLogSync? _settingsServerLogSync;
ServerLogSync? _mainServerLogSync;

/// Position + size the window as a full-width dock panel anchored to the bottom
/// edge of the primary screen. Called before every show() so the panel always
/// slides up from the bottom at full width, regardless of where it was last.
///
/// Layout (per the UX spec):
///   - full screen width
///   - ~360px tall (fits ~2-3 rows of cards, scrollable)
///   - bottom edge flush with the screen's visible (not menu-bar) bottom edge
///   - non-resizable (minimumSize == size), frameless, always-on-top
Future<void> _repositionDock(DockOrientation orientation,
    {bool isFullScreen = false}) async {
  try {
    final primaryDisplay = await screenRetriever.getPrimaryDisplay();
    final screenWidth =
        primaryDisplay.visibleSize?.width ?? primaryDisplay.size.width;
    final screenHeight =
        primaryDisplay.visibleSize?.height ?? primaryDisplay.size.height;
    final screenX = primaryDisplay.visiblePosition?.dx ?? 0.0;
    final screenY = primaryDisplay.visiblePosition?.dy ?? 0.0;

    final bounds = dockBounds(
      orientation: orientation,
      visibleFrame: Rect.fromLTWH(screenX, screenY, screenWidth, screenHeight),
      isFullScreen: isFullScreen,
    );
    final size = bounds.size;

    await windowManager.setSize(size);
    await windowManager.setMinimumSize(size);
    await windowManager.setMaximumSize(size);
    await windowManager.setResizable(false);
    await windowManager.setPosition(bounds.topLeft);
  } catch (e) {
    print('⚠️ Error positioning clipboard dock: $e');
  }
}

/// Configure the native window (size, position, title, frameless styling,
/// always-on-top, etc.) on a retrying timer, but only AFTER the FlutterView is
/// attached. This is the crux of the macOS launch-crash fix.
///
/// window_manager 0.5.1 (0.5.2 is byte-identical) is fundamentally unsafe on a
/// non-foreground, merged-UI+platform-thread launch: its `ensureInitialized()`
/// and every window accessor (isFullScreen/isMaximized/setTitleBarStyle/
/// setAsFrameless/...) resolve the NSWindow via `(registrar.view?.window)!`.
/// The registrar's view is nil at engine-init, so ANY such call made before the
/// first frame force-unwraps nil and raises EXC_BREAKPOINT (SIGTRAP), killing
/// the process ~1ms in — before Dart user code runs and before a Dart try/catch
/// can intercept a native Swift trap.
///
/// The only safe ordering is: let the engine create the window (first frame),
/// then initialize + configure. So we register a post-frame callback that first
/// calls ensureInitialized() (now safe: the view exists) and then applies every
/// window property. A retry ladder rides out the small window between the first
/// frame and the NSWindow actually being assigned.
Future<bool> _applyWindowConfig({
  required Offset position,
  required Size size,
  Size? minimumSize,
  Size? maximumSize,
  String? title,
  bool? alwaysOnTop,
  bool? skipTaskbar,
  Color? backgroundColor,
}) async {
  // Seed the plugin's _mainWindow reference. Safe here (post-frame), not from
  // main() top. The plugin's _inited guard makes repeated calls idempotent.
  await windowManager.ensureInitialized();
  // Every call below force-unwraps the window; once _inited ran with a live
  // view, _mainWindow is set, so these are safe. We still guard each so a
  // residual issue degrades to a normal window instead of an assertion.
  try {
    await windowManager.setAsFrameless();
  } catch (e) {
    print('⚠️ setAsFrameless skipped: $e');
    return false;
  }
  try {
    await windowManager.setTitleBarStyle(TitleBarStyle.hidden,
        windowButtonVisibility: false);
  } catch (e) {
    print(
        '⚠️ setTitleBarStyle skipped (falling back to default title bar): $e');
    return false;
  }
  try {
    await windowManager.setPosition(position);
    await windowManager.setSize(size);
    if (minimumSize != null) await windowManager.setMinimumSize(minimumSize);
    if (maximumSize != null) await windowManager.setMaximumSize(maximumSize);
    await windowManager.setResizable(false);
    if (title != null) await windowManager.setTitle(title);
    if (alwaysOnTop != null) await windowManager.setAlwaysOnTop(alwaysOnTop);
    if (skipTaskbar != null) await windowManager.setSkipTaskbar(skipTaskbar);
    if (backgroundColor != null) {
      await windowManager.setBackgroundColor(backgroundColor);
    }
    await windowManager.setPreventClose(true);
    // Deliberately do NOT end hidden: a launch that produces no visible window
    // is indistinguishable from "the app did not start". Order the dock front
    // explicitly — leaving it merely un-hidden was not enough on an accessory
    // app (the NSWindow was never ordered front on a cold launch).
    await windowManager.show();
    await windowManager.focus();
  } catch (e) {
    print('⚠️ Window property configuration partially failed: $e');
  }
  return true;
}

/// Register the post-frame + retry-ladder driver that runs [_applyWindowConfig]
/// once the native window is realized.
void _scheduleWindowConfig({
  required Offset position,
  required Size size,
  Size? minimumSize,
  Size? maximumSize,
  String? title,
  bool? alwaysOnTop,
  bool? skipTaskbar,
  Color? backgroundColor,
}) {
  // The trap is in the FIRST call that resolves registrar.view?.window (that is
  // ensureInitialized's (registrar.view?.window)! on macOS). In this merged
  // UI+platform-thread launch the NSWindow is nil at the very first post-frame
  // boundary — it is assigned a little later. So the ladder must NOT start at
  // 0ms (a post-frame ensureInitialized at the first frame would still force-
  // unwrap nil and raise EXC_BREAKPOINT, killing the process before any later
  // retry could run). Start at 200ms, by which point the window is realized.
  final delays = [
    const Duration(milliseconds: 200),
    const Duration(milliseconds: 400),
    const Duration(milliseconds: 800),
    const Duration(milliseconds: 1500),
    const Duration(milliseconds: 3000),
  ];
  Timer? timer;
  Future<void> run(int index) async {
    if (index >= delays.length) {
      timer?.cancel();
      print(
          '⚠️ Window never became ready for configuration; continuing with default window.');
      return;
    }
    final ok = await _applyWindowConfig(
      position: position,
      size: size,
      minimumSize: minimumSize,
      maximumSize: maximumSize,
      title: title,
      alwaysOnTop: alwaysOnTop,
      skipTaskbar: skipTaskbar,
      backgroundColor: backgroundColor,
    );
    if (ok) {
      timer?.cancel();
    } else if (index + 1 < delays.length) {
      timer = Timer(delays[index + 1] - delays[index], () => run(index + 1));
    } else {
      timer?.cancel();
      print('⚠️ Exhausted window-config retries; using default window.');
    }
  }

  // Arm the first attempt on the post-frame boundary but with the ladder's
  // FIRST delay (200ms), never 0ms — see comment above. The post-frame anchor
  // simply gives us a stable 'app is up' reference point from which to measure
  // the wait until the native window is realized.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    timer = Timer(delays[0], () => run(0));
  });
}

// Build-phase crashes (e.g. a widget throwing during scroll) used to replace
// the ENTIRE window with the default giant red ErrorWidget, making it look
// like "all items vanished". Render a compact, non-destructive placeholder
// instead — the real exception plus stack trace is still captured in the
// DiagnosticsService log buffer (Logs tab) via installGlobalErrorHooks.
// Set ONCE here so the fallback remains stable across rebuilds.
void _installErrorWidgetBuilder() {
  ErrorWidget.builder = (FlutterErrorDetails details) {
    final contextDescription = details.context?.toDescription();
    final location = [
      if (details.library != null && details.library!.isNotEmpty)
        details.library!,
      if (contextDescription != null && contextDescription.isNotEmpty)
        contextDescription,
    ].join(' · ');
    final stackExcerpt = details.stack
        ?.toString()
        .split('\n')
        .where((line) => line.trim().isNotEmpty)
        .take(6)
        .join('\n');

    // ErrorWidget is often inserted inside the scrollable clipboard grid. It
    // must not create a nested scrollable or selectable-text drag recognizer:
    // either can win the gesture arena and make the parent grid feel frozen.
    return IgnorePointer(
      child: Container(
        alignment: Alignment.center,
        margin: const EdgeInsets.all(6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppTheme.baseDark.withValues(alpha: 0.96),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppTheme.coralColor.withValues(alpha: 0.7)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.warning_amber_rounded,
                    size: 15, color: AppTheme.coralColor),
                SizedBox(width: 6),
                Text(
                  'THIS CLIP FAILED TO RENDER',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.coralColor,
                    letterSpacing: 0.3,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              details.exceptionAsString(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppTheme.textBright,
              ),
            ),
            if (location.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                location,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
            if (stackExcerpt != null && stackExcerpt.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                stackExcerpt,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 9,
                  fontFamily: 'monospace',
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
            const SizedBox(height: 5),
            const Text(
              'Open Diagnostics → Logs and expand the red Flutter entry for its stack.',
              style: TextStyle(fontSize: 10, color: AppTheme.textSecondary),
            ),
          ],
        ),
      ),
    );
  };
}

void main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  _installErrorWidgetBuilder();

  // App-wide observability: capture framework errors and uncaught async
  // failures into the in-app Logs buffer (bottom-left diagnostics bar).
  // Runs for every engine (main dock + settings window).
  DiagnosticsService.instance.installGlobalErrorHooks();

  // Routing for Multi-Window (desktop_multi_window)
  if (args.isNotEmpty && args[0] == 'multi_window') {
    final windowArgs = args.length > 2 ? args[2] : '';

    if (windowArgs == 'settings') {
      // Secondary engine: build its own service graph (engines don't share
      // state with the main window's isolate).
      final settingsWindowService = PocketBaseService();
      final settingsPbManager = PocketBaseManager();
      try {
        await settingsPbManager.initialize();
        await settingsWindowService.initialize(
            dataDir: settingsPbManager.dataDir);
      } catch (e) {
        print('⚠️ Settings window PocketBase init error: $e');
      }
      // Hook-side logs (app_logs) -> this window's in-app Logs tab.
      _settingsServerLogSync = ServerLogSync(settingsWindowService);
      unawaited(_settingsServerLogSync!.start());
      final settingsClipboardService = ClipboardService(settingsWindowService);
      final settingsProvider = SettingsProvider(settingsWindowService);
      final clipboardProvider = ClipboardProvider(
        settingsWindowService,
        settingsClipboardService,
        startMonitoring: false,
        // This engine only mirrors history for the sidebar statistics. Skip URL
        // metadata prefetching: the main window already does that work, and
        // doing it twice per copy would double outbound requests for no gain.
        prefetchUrlMetadata: false,
      );
      final viewProvider = ViewProvider();
      // The settings window runs in its own engine isolate but must NOT
      // re-register the global hot keys the main window already owns.
      final shortcutService = ShortcutService(ownsNativeRegistration: false);
      try {
        await shortcutService.initialize();
      } catch (_) {}
      shortcutService.onViewSyncChanged = (Map<dynamic, dynamic> payload) {
        // Cross-engine view sync arrives on the platform channel; applying it
        // synchronously can notifyListeners() while a Settings pane is in the
        // middle of building (user interacts as the broadcast lands), which
        // threw "Null check operator used on a null value" inside the pane's
        // SegmentedButton/switch rows. Defer past the current build/frame.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          viewProvider.applyRemoteSync(payload);
        });
      };
      // Fire-and-forget load; UI watches isLoading.
      unawaited(settingsProvider.loadSettings());
      // This engine renders the Settings sidebar statistics, so it needs the
      // history itself: without this its counters always read zero. It keeps a
      // realtime subscription so the numbers stay correct while the window is
      // open, and seeding is duplicate-safe so both engines can create the
      // starter tags without producing duplicates.
      unawaited(clipboardProvider.refresh());

      runApp(
        MultiProvider(
          providers: [
            Provider<PocketBaseService>.value(
              value: settingsWindowService,
            ),
            ChangeNotifierProvider<SettingsProvider>.value(
              value: settingsProvider,
            ),
            ChangeNotifierProvider<ClipboardProvider>.value(
              value: clipboardProvider,
            ),
            ChangeNotifierProvider<ViewProvider>.value(
              value: viewProvider,
            ),
            ChangeNotifierProvider<ShortcutService>.value(
              value: shortcutService,
            ),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: ThemeMode.system,
            home: const SettingsWindowContent(),
          ),
        ),
      );
      return;
    }
  }

  // NOTE: we deliberately do NOT call windowManager.ensureInitialized() here.
  // In window_manager 0.5.1/0.5.2 on macOS, that call runs
  //   windowManager.mainWindow = (registrar.view?.window)!
  // and force-unwraps the registrar's view. When the app launches
  // non-foregrounded with merged UI+platform threads, registrar.view is still
  // nil at engine-init, so the force-unwrap traps (EXC_BREAKPOINT) ~1ms into
  // the process — before any Dart post-frame code runs and before a Dart
  // try/catch can help. We instead initialize window_manager lazily, from the
  // first rendered frame, by which point the view (and its NSWindow) exist.
  // See _scheduleWindowConfig / _applyWindowConfig.

  double screenWidth = 1440.0;
  double screenHeight = 900.0;
  double screenX = 0.0;
  double screenY = 0.0;

  try {
    final primaryDisplay = await screenRetriever.getPrimaryDisplay();
    screenWidth =
        primaryDisplay.visibleSize?.width ?? primaryDisplay.size.width;
    screenHeight =
        primaryDisplay.visibleSize?.height ?? primaryDisplay.size.height;
    screenX = primaryDisplay.visiblePosition?.dx ?? 0.0;
    screenY = primaryDisplay.visiblePosition?.dy ?? 0.0;
  } catch (e) {
    print('⚠️ Could not query primary display: $e');
  }

  final orientation = await loadDockOrientation();
  final initialBounds = dockBounds(
    orientation: orientation,
    visibleFrame: Rect.fromLTWH(screenX, screenY, screenWidth, screenHeight),
  );

  // We do NOT use windowManager.waitUntilReadyToShow(...) here. Although its
  // native implementation is a no-op, its Dart wrapper unconditionally awaits
  // isFullScreen()/isMaximized()/isMinimized(), and each of those force-unwraps
  // registrar.view?.window! (via WindowManager.mainWindow). On a non-foreground,
  // merged-thread launch that window is nil at engine-init, so those calls trap
  // (EXC_BREAKPOINT) ~1ms into the process, before any Dart user code runs.
  //
  // Instead we apply every window property ourselves, from the first rendered
  // frame (post-frame callback), after ensureInitialized() has safely seeded the
  // native window reference. See _scheduleWindowConfig below.
  _scheduleWindowConfig(
    position: initialBounds.topLeft,
    size: initialBounds.size,
    // Non-resizable: lock the panel to exactly its dock size.
    minimumSize: initialBounds.size,
    maximumSize: initialBounds.size,
    title: 'Clipboard Manager',
    alwaysOnTop: true,
    skipTaskbar: true,
  );

  // Initialize PocketBase manager and start server
  final pocketBaseManager = PocketBaseManager();
  await pocketBaseManager.initialize();

  // Always go through startServer: it verifies the listener actually owns THIS
  // data directory. A bare isServerRunning() probe treats any PocketBase on
  // :8099 as ours, so an unrelated server on the same port made the app read
  // someone else's database and fail every query with "Missing collection
  // context" (observed on Linux, where another PocketBase listened on *:8099).
  final started = await pocketBaseManager.startServer(maxRetries: 2);
  if (!started) {
    DiagnosticsService.instance.error(
        'pocketbase',
        'PocketBase unavailable: port ${pocketBaseManager.port} is held by '
        'another process or the server failed to start after retries. '
        'Clipboard history cannot save copies. Check what listens on '
        '${pocketBaseManager.port} and the database directory permissions.');
    unawaited(NotificationService.instance.show(
        title: 'Clipboard history unavailable',
        body: 'PocketBase could not start or its port is taken by another app. '
            'Copies may not be saved; open Diagnostics → Logs for the details.'));
    print('⏳ Waiting additional time for server to start...');
    await Future.delayed(const Duration(seconds: 2));
  }

  // Initialize services
  final pocketBaseService = PocketBaseService();
  final clipboardService = ClipboardService(pocketBaseService);
  final shortcutService = ShortcutService();

  // Surface capture failures where the user will actually see them. The dock
  // is small and often hidden, so a native Notification Center banner is the
  // only reliable way to learn that clips stopped being recorded.
  unawaited(NotificationService.instance.ensurePermission());
  clipboardService.onCaptureFailure = (message, error) {
    unawaited(NotificationService.instance.show(
      title: 'Clipboard capture problem',
      body: message.length > 180 ? '${message.substring(0, 180)}…' : message,
    ));
  };
  clipboardService.onCaptureRecovered = (message) {
    unawaited(NotificationService.instance.show(
      title: 'Clipboard capture recovered',
      body: message,
    ));
  };

  // Initialize and authenticate PocketBase
  try {
    await pocketBaseService.initialize(dataDir: pocketBaseManager.dataDir);
  } catch (e) {
    print('⚠️ PocketBase init error: $e');
  }

  // Hook-side logs (app_logs) -> this window's in-app Logs tab.
  _mainServerLogSync = ServerLogSync(pocketBaseService);
  unawaited(_mainServerLogSync!.start());
  unawaited(_startResourceSampler());

  // Self-healing guard: if the PocketBase process this app is responsible for
  // dies or was never adopted (crash, watchdog giving up, port fight with
  // another instance), bring it back instead of leaving the dock with a dead
  // backend and "settings don't save". Deliberately best-effort and async so
  // it can never block the UI.
  unawaited(_ensurePocketBaseAlive(
    pocketBaseManager,
    pocketBaseService,
  ));

  // Initialize global shortcuts
  await shortcutService.initialize();

  // The main window renders AI metadata (prompt chips, ratings) and owns the
  // model/provider state shown when Settings opens. Previously loadSettings()
  // ran ONLY in the Settings multi-window engine, so the main engine kept the
  // in-code defaults — and, because ai_model is seeded as "" in the DB, the
  // model dropdown always read as "not selected". Load it here too (fire and
  // forget so boot is not blocked on the network); the empty-model self-heal
  // in SettingsProvider.loadSettings then persists the resolved default.
  final mainSettingsProvider = SettingsProvider(pocketBaseService);
  unawaited(mainSettingsProvider.loadSettings());

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (_) => ViewProvider(),
        ),
        ChangeNotifierProvider(
          create: (_) => ClipboardProvider(pocketBaseService, clipboardService),
        ),
        ChangeNotifierProvider(
          create: (_) => CustomPromptProvider(pocketBaseService),
        ),
        ChangeNotifierProvider.value(
          value: mainSettingsProvider,
        ),
        ChangeNotifierProvider(
          create: (_) => SnippetProvider(pocketBaseService),
        ),
        ChangeNotifierProvider(
          create: (_) => TodoProvider(pocketBaseService),
        ),
      ],
      child: MyApp(
        pocketBaseManager: pocketBaseManager,
        shortcutService: shortcutService,
      ),
    ),
  );
}

/// Logs this process's open file-descriptor count every 5 minutes so a slow
/// fd leak (the "works for a day, then breaks" pattern) shows up as a rising
/// number in the Logs tab instead of being guessed at. On platforms without
/// /proc or lsof the sampler says so once, rather than failing silently.
Future<void> _startResourceSampler() async {
  const interval = Duration(minutes: 5);
  var warnedUnsupported = false;
  while (true) {
    await Future<void>.delayed(interval);
    try {
      final count = await _openFdCount();
      if (count < 0) {
        if (!warnedUnsupported) {
          warnedUnsupported = true;
          DiagnosticsService.instance.info(
              'resources', 'fd sampling unavailable on this platform');
        }
        return;
      }
      DiagnosticsService.instance.info(
          'resources', 'open file descriptors: $count (sampled every 5 min)');
      final heapMb = ProcessInfo.currentRss / (1024 * 1024);
      DiagnosticsService.instance.info(
          'resources',
          'process RSS: ${heapMb.toStringAsFixed(0)} MB '
          '(sampled every 5 min; a steady climb means a leak)');
    } catch (e) {
      DiagnosticsService.instance
          .warn('resources', 'fd sampling failed', error: e);
    }
  }
}

/// Count of open fds for this process, or -1 when unsupported.
Future<int> _openFdCount() async {
  if (Platform.isLinux) {
    return (await Directory('/proc/self/fd').list().toList()).length;
  }
  if (Platform.isMacOS) {
    final result = await Process.run('lsof', ['-p', '$pid', '-nP']);
    return result.stdout.toString().split('\n').where((l) => l.isNotEmpty).length;
  }
  return -1;
}

/// Keeps PocketBase alive for the main window and re-syncs the superuser
/// session after a recovery.
///
/// Checked every 45s. A TCP port probe alone is not enough: a wedged server
/// keeps the port open but never answers, which is exactly the state that used
/// to hang clipboard saves forever while the UI looked healthy. So the probe
/// is an HTTP `/api/health` request with a hard timeout.
Future<void> _ensurePocketBaseAlive(
  PocketBaseManager manager,
  PocketBaseService service,
) async {
  const interval = Duration(seconds: 45);
  // One failed HTTP check could be a transient blip; require two in a row
  // (~90s) before tearing down and restarting a server we started.
  var unhealthyChecks = 0;
  DateTime? lastBackendFailureNoticeAt;
  void notifyBackendFailure(String body) {
    final now = DateTime.now();
    final last = lastBackendFailureNoticeAt;
    if (last != null && now.difference(last) < const Duration(minutes: 5)) {
      return;
    }
    lastBackendFailureNoticeAt = now;
    unawaited(NotificationService.instance.show(
        title: 'Clipboard storage problem', body: body));
  }
  while (true) {
    await Future<void>.delayed(interval);
    try {
      if (!manager.isServing) {
        // Our server is not our responsibility (never started or gave up).
        continue;
      }
      final tcpUp = await manager.isServerRunning();
      final healthy = tcpUp && await _probeHealth(manager.port);
      if (healthy) {
        unhealthyChecks = 0;
        continue;
      }
      DiagnosticsService.instance.error(
          'pocketbase',
          'Health probe failed (tcp=$tcpUp); '
          '${manager.weStartedServer ? 'self-heal will retry/restart' : 'this app does not own the server and will not restart it'}');
      notifyBackendFailure(tcpUp
          ? 'PocketBase accepted connections but /api/health failed. '
              'Clipboard copies may not be saved; automatic recovery is checking again.'
          : 'PocketBase is not listening on port ${manager.port}. '
              'Clipboard copies cannot be saved.');
      if (tcpUp) {
        unhealthyChecks++;
        if (unhealthyChecks < 2) {
          print('⚠️ PocketBase health probe failed; will retry before restart');
          continue;
        }
      }
      unhealthyChecks = 0;

      // Never fight a server this process did not start.
      if (!manager.weStartedServer) continue;

      print('🔁 PocketBase unhealthy (tcp=$tcpUp, http=false); restarting');
      await manager.stopServer();
      final started = await manager.startServer(
        createSuperuser: false,
        maxRetries: 1,
      );
      if (!started) {
        DiagnosticsService.instance.error(
            'pocketbase',
            'PocketBase restart failed after a health failure; inspect server startup logs and bundled binary/data directory permissions');
        notifyBackendFailure(
            'Automatic PocketBase restart failed. Open Clipboard Manager → Diagnostics → Logs; check PocketBase startup and database permissions.');
        continue;
      }

      // Give the server a moment to open its port, then re-sync credentials
      // and retry superuser auth once — the restarted instance owns the
      // database and may have rotated the session state.
      await Future<void>.delayed(const Duration(seconds: 2));
      await service.reconnect();
      print('🔁 PocketBase recovered; superuser session re-established: '
          '${service.isAuthenticated}');
      DiagnosticsService.instance.info(
          'pocketbase',
          'Self-heal restarted PocketBase on port ${manager.port}; '
          'superuser auth=${service.isAuthenticated}. Realtime streams re-subscribe.');
      unawaited(NotificationService.instance.show(
          title: 'Clipboard storage recovered',
          body: 'PocketBase is responding again; clipboard capture can save copies.'));
      // The startup loadItems may have exhausted its retries while the
      // server was still down (boot race), leaving the UI stuck on the
      // empty state forever even though capture kept working. Reload the
      // history now that the backend is back.
      try {
        final navCtx = MyApp.navigatorKey.currentContext;
        if (navCtx != null && navCtx.mounted) {
          final cp = navCtx.read<ClipboardProvider>();
          if (cp.items.isEmpty || cp.error != null) {
            unawaited(cp.loadItems());
          }
        }
      } catch (_) {}
    } catch (e) {
      DiagnosticsService.instance.error(
          'pocketbase', 'PocketBase self-heal check crashed; retrying in 45s',
          error: e);
      notifyBackendFailure(
          'PocketBase health/recovery check crashed. Open Diagnostics → Logs for the error and restart details.');
      print('⚠️ PocketBase self-heal check failed: $e');
    }
  }
}

/// HTTP-level health probe. Returns false when the server accepts the socket
/// but never completes the request, which is the wedge that silently killed
/// clipboard capture.
Future<bool> _probeHealth(String port) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 3);
  try {
    final request = await client
        .getUrl(Uri.parse('http://127.0.0.1:$port/api/health'))
        .timeout(const Duration(seconds: 4));
    final response =
        await request.close().timeout(const Duration(seconds: 4));
    await response.drain<void>().timeout(const Duration(seconds: 3));
    return response.statusCode == 200;
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}

class MyApp extends StatefulWidget {
  final PocketBaseManager pocketBaseManager;
  final ShortcutService shortcutService;

  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  const MyApp({
    super.key,
    required this.pocketBaseManager,
    required this.shortcutService,
  });

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WindowListener, WidgetsBindingObserver {
  late KeyEventCallback _keyCallback;

  /// Blur events inside this window are ignored. On a cold launch the dock is
  /// shown but does not become the key window (the app is an accessory), which
  /// fires onWindowBlur and used to hide it again within a frame — the launch
  /// then looked like "the app never started".
  final DateTime _ignoreBlurUntil = DateTime.now().add(const Duration(seconds: 6));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    windowManager.addListener(this);
    _keyCallback = (KeyEvent event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        if (mounted) {
          final vp = context.read<ViewProvider>();
          if (!vp.isPinned) {
            debugPrint('🔵 ESCAPE (HardwareKeyboard) -> HIDING WINDOW');
            windowManager.hide();
            return true;
          }
        }
      }
      // Cmd+K to open Smart Command Bar
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.keyK &&
          HardwareKeyboard.instance.isMetaPressed) {
        if (mounted) {
          SmartCommandBar.show(context);
          return true;
        }
      }
      return false;
    };
    HardwareKeyboard.instance.addHandler(_keyCallback);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _setupShortcuts();
    });
  }

  void _setupShortcuts() {
    widget.shortcutService.onToggleApp = () async {
      final visible = await windowManager.isVisible();
      if (visible) {
        await windowManager.hide();
      } else {
        // Settings runs in its own engine, so it can only persist the chosen
        // orientation. Re-read shared prefs on every show and sync the main
        // engine before resizing, otherwise the panel keeps its old geometry.
        // Resolve the provider before the first await so we never touch
        // BuildContext across an async gap.
        final viewProvider = mounted ? context.read<ViewProvider>() : null;
        if (viewProvider != null) {
          await viewProvider.reloadFromDisk();
        }
        final persistedOrientation =
            viewProvider?.dockOrientation ?? await loadDockOrientation();
        await _repositionDock(
          persistedOrientation,
          isFullScreen: viewProvider?.isFullScreen ?? false,
        );
        await windowManager.show();
        await windowManager.focus();
        // Realtime keeps the in-memory list current while the popup is hidden.
        // Do not start a full refresh here: repeated focus/show callbacks used
        // to create overlapping list loads for every shortcut open.
      }
    };

    widget.shortcutService.onQuickPaste = (int index) {
      final provider = context.read<ClipboardProvider>();
      final vp = context.read<ViewProvider>();
      final items = provider.filteredItems;
      if (index <= items.length) {
        final item = items[index - 1];
        provider.copyItem(item);
        if (!vp.isPinned) {
          windowManager.hide();
        }
      }
    };

    widget.shortcutService.onOpenSettings = () {
      SettingsWindow.open();
    };

    widget.shortcutService.onViewSyncChanged =
        (Map<dynamic, dynamic> payload) async {
      if (!mounted) return;
      final vp = context.read<ViewProvider>();
      final cp = context.read<ClipboardProvider>();
      final orientationChanged = vp.applyRemoteSync(payload);
      // Sync paste-stack order and prefetch flag into ClipboardProvider/Service
      cp.setPasteStackOrder(
        vp.pasteStackOrder == 'lifo'
            ? PasteStackOrder.lifo
            : PasteStackOrder.fifo,
      );
      cp.clipboardService.prefetchUrlMetadata = vp.prefetchUrlMetadata;
      if (orientationChanged) {
        await _repositionDock(
          vp.dockOrientation,
          isFullScreen: vp.isFullScreen,
        );
      }
    };
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_keyCallback);
    windowManager.removeListener(this);
    widget.shortcutService.dispose();
    widget.pocketBaseManager.stopServer();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;
    DiagnosticsService.instance.info(
        'lifecycle', 'App resumed after sleep/background; checking capture and backend');
    final provider = context.read<ClipboardProvider>();
    provider.clipboardService.ensureMonitoring();
    unawaited(_recoverAfterResume(provider));
  }

  Future<void> _recoverAfterResume(ClipboardProvider provider) async {
    try {
      final serverRunning = await widget.pocketBaseManager.isServerRunning();
      final backendHealthy = serverRunning &&
          await _probeHealth(widget.pocketBaseManager.port);
      if (!backendHealthy) {
        DiagnosticsService.instance.warn(
            'lifecycle',
            'PocketBase is unhealthy after resume; 45-second self-heal '
            'watchdog will restart it if the next health probe also fails');
      }
      if (!mounted) return;
      await provider.refreshMetadata();
      if (provider.error != null || provider.items.isEmpty) {
        unawaited(provider.loadItems());
      }
      DiagnosticsService.instance.info(
          'lifecycle', 'Resume recovery completed; capture monitor confirmed active');
    } catch (e) {
      DiagnosticsService.instance.error(
          'lifecycle', 'Resume recovery failed; check PocketBase and clipboard capture',
          error: e);
    }
  }

  // ── WindowListener ──

  @override
  void onWindowClose() async {
    await windowManager.hide();
  }

  @override
  void onWindowFocus() {
    // Realtime keeps the in-memory list current while the popup is hidden, so
    // the full history is NOT reloaded here: doing that raced the shortcut-show
    // refresh and could transiently replace the visible list with an older
    // response. Tags, workspaces, and view preferences (like grid columns or
    // orientation) do need re-reading, because they are edited in the Settings
    // window's separate engine.
    if (mounted) {
      context.read<ClipboardProvider>().refreshMetadata();
      context.read<ViewProvider>().reloadFromDisk();
    }
  }

  @override
  void onWindowBlur() {
    if (!mounted) return;
    if (DateTime.now().isBefore(_ignoreBlurUntil)) {
      debugPrint('🔵 WINDOW BLUR ignored (launch grace)');
      return;
    }
    debugPrint('🔵 WINDOW BLUR DETECTED');
    final vp = context.read<ViewProvider>();
    // Auto-hide when user clicks outside unless pinned
    if (!vp.isPinned) {
      debugPrint('🔵 HIDING WINDOW ON BLUR');
      windowManager.hide();
    }
  }

  // ── Build with Escape-to-hide ──
  @override
  Widget build(BuildContext context) {
    return Shortcuts(
      shortcuts: <LogicalKeySet, Intent>{
        LogicalKeySet(LogicalKeyboardKey.escape): const _HideWindowIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _HideWindowIntent: _HideWindowAction(),
        },
        child: MaterialApp(
          navigatorKey: MyApp.navigatorKey,
          title: 'Clipboard Manager',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeMode.dark,
          home: const HomeScreen(),
        ),
      ),
    );
  }
}

class _HideWindowIntent extends Intent {
  const _HideWindowIntent();
}

class _HideWindowAction extends Action<_HideWindowIntent> {
  @override
  Object? invoke(_HideWindowIntent intent) {
    debugPrint('🔵 ESCAPE KEY DETECTED -> HIDING WINDOW');
    windowManager.hide();
    return null;
  }
}
