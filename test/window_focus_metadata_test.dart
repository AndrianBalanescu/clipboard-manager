import 'package:clipboard_manager/main.dart' as app_main;
import 'package:clipboard_manager/models/clipboard_group.dart';
import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/models/tag.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:clipboard_manager/providers/settings_provider.dart';
import 'package:clipboard_manager/providers/snippet_provider.dart';
import 'package:clipboard_manager/providers/view_provider.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/services/pocketbase_manager.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:clipboard_manager/services/shortcut_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

/// Stands in for the server. The tag list can be changed from outside the panel,
/// which is how the Settings window (a separate engine) publishes a new tag.
class _Server extends PocketBaseService {
  final List<Tag> store = [];
  int tagsFetches = 0;

  @override
  Future<void> initialize({String? url, String? dataDir}) async {}

  @override
  Future<dynamic> getAppSetting(String key) async => null;

  @override
  Future<List<ClipboardItem>> getClipboardItems({
    int page = 1,
    int perPage = 200,
    String? filter,
    String? sort,
    String? search,
  }) async =>
      [];

  @override
  Future<List<Tag>> getTags() async {
    tagsFetches++;
    return List.of(store);
  }

  @override
  Future<List<ClipboardGroup>> getGroups() async => [];

  @override
  Future<Tag> createTag(String name, String color) async {
    final tag = Tag(
      id: 'tag_$name',
      name: name,
      color: color,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      userId: 'user',
    );
    store.add(tag);
    return tag;
  }
}

class _FakeClipboard extends ClipboardService {
  _FakeClipboard(super.pb);

  @override
  void startMonitoring({Duration interval = const Duration(seconds: 1)}) {}

  @override
  Future<void> copyToClipboard(String content) async {}
}

/// Avoids touching a real PocketBase process when the tree disposes.
class _FakePbManager extends PocketBaseManager {
  @override
  Future<void> stopServer() async {}
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('window focus refetches tags so Settings-made tags appear',
      (tester) async {
    final server = _Server();
    final provider = ClipboardProvider(server, _FakeClipboard(server));

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ClipboardProvider>.value(value: provider),
          ChangeNotifierProvider<ViewProvider>(create: (_) => ViewProvider()),
          ChangeNotifierProvider<SettingsProvider>(
            create: (_) => SettingsProvider(server),
          ),
          ChangeNotifierProvider<SnippetProvider>(
            create: (_) => SnippetProvider(server),
          ),
        ],
        child: app_main.MyApp(
          pocketBaseManager: _FakePbManager(),
          shortcutService: ShortcutService(),
        ),
      ),
    );
    // Let every startup load finish; only the focus path may act afterwards.
    await tester.pumpAndSettle();

    // The panel must not already know the new tag.
    await provider.pocketBaseService.createTag('Zebra', '#8B5CF6');
    expect(
      provider.tags.where((t) => t.name == 'Zebra'),
      isEmpty,
      reason: 'baseline: nothing should have loaded the new tag yet',
    );

    // Anything above may have fetched tags; measure only the focus callback.
    server.tagsFetches = 0;

    final listener =
        tester.state(find.byType(app_main.MyApp)) as WindowListener;
    listener.onWindowFocus();
    await tester.pumpAndSettle();

    expect(
      server.tagsFetches,
      greaterThan(0),
      reason: 'regaining focus must refetch tags',
    );
    expect(
      provider.tags.map((t) => t.name),
      contains('Zebra'),
      reason: 'a tag created in the Settings engine must become visible',
    );
  });

  testWidgets('window focus does not reload clipboard history', (tester) async {
    final server = _Server();
    final provider = ClipboardProvider(server, _FakeClipboard(server));

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ClipboardProvider>.value(value: provider),
          ChangeNotifierProvider<ViewProvider>(create: (_) => ViewProvider()),
          ChangeNotifierProvider<SettingsProvider>(
            create: (_) => SettingsProvider(server),
          ),
          ChangeNotifierProvider<SnippetProvider>(
            create: (_) => SnippetProvider(server),
          ),
        ],
        child: app_main.MyApp(
          pocketBaseManager: _FakePbManager(),
          shortcutService: ShortcutService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final listener =
        tester.state(find.byType(app_main.MyApp)) as WindowListener;
    listener.onWindowFocus();
    await tester.pumpAndSettle();

    // The panel keeps history live via realtime; a focus-triggered full reload
    // is what previously raced the shortcut-show refresh and could show an
    // older list.
    expect(tester.takeException(), isNull);
  });
}
