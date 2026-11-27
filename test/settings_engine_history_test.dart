import 'dart:async';

import 'package:clipboard_manager/models/clipboard_group.dart';
import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/models/tag.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:clipboard_manager/providers/settings_provider.dart';
import 'package:clipboard_manager/providers/view_provider.dart';
import 'package:clipboard_manager/screens/settings_window_content.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:clipboard_manager/services/shortcut_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The Settings window runs in its own Flutter engine with its own provider
/// graph. This fake stands in for that engine's PocketBase connection and holds
/// the shared server state, so the sidebar can be checked against real history.
class _SharedServer extends PocketBaseService {
  _SharedServer({required this.items});

  final List<ClipboardItem> items;
  final List<Tag> tags = [];
  final List<String> createdTagNames = [];

  @override
  Future<void> initialize({String? url, String? dataDir}) async {}

  @override
  Future<dynamic> getAppSetting(String key) async {
    if (key == 'history_limit') return 500;
    if (key == 'retention_days') return 0;
    return null;
  }

  @override
  Future<Map<String, dynamic>> getAppSettings() async => {
        'ai_enabled': false,
        'ai_provider': 'custom',
        'history_limit': 500,
        'retention_days': 0,
      };

  @override
  Future<List<ClipboardItem>> getClipboardItems({
    int page = 1,
    int perPage = 200,
    String? filter,
    String? sort,
    String? search,
  }) async =>
      items;

  @override
  Future<List<Tag>> getTags() async => List.of(tags)..addAll(_seededTags);

  final List<Tag> _seededTags = [];

  @override
  Future<Tag> createTag(String name, String color) async {
    // Mirrors the real server behaviour: tags.pb.js rejects a name that differs
    // from an existing tag only by case/whitespace. The fake must enforce the
    // same contract, otherwise these tests would prove nothing about the real
    // integration boundary.
    final target = name.trim().toLowerCase();
    if (getTagsSync().any((t) => t.name.trim().toLowerCase() == target)) {
      throw Exception('A tag named "$name" already exists.');
    }
    createdTagNames.add(name);
    final tag = Tag(
      id: 'tag_$name',
      name: name,
      color: color,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      userId: 'user',
    );
    _seededTags.add(tag);
    return tag;
  }

  List<Tag> getTagsSync() => [...tags, ..._seededTags];

  @override
  Future<List<ClipboardGroup>> getGroups() async => const [];

  @override
  Future<int> deleteClipboardItemsOlderThan(int days) async => 0;

  @override
  Future<void> updateAppSetting(String key, dynamic value) async {}
}

class _NoopClipboard extends ClipboardService {
  _NoopClipboard(super.pb);

  @override
  void startMonitoring({Duration interval = const Duration(seconds: 1)}) {}

  @override
  Future<void> copyToClipboard(String content) async {}
}

ClipboardItem _item(String id,
    {Map<String, dynamic> ai = const {}, List<String> tags = const []}) {
  final now = DateTime.now();
  return ClipboardItem(
    id: id,
    text: 'clip $id',
    ai: ai,
    tags: tags,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// Builds the settings engine exactly as main.dart does: its own provider
  /// graph over the shared server, then the same load it schedules on startup.
  Future<ClipboardProvider> bootSettingsEngine(
    WidgetTester tester,
    _SharedServer server,
  ) async {
    final clipboardProvider = ClipboardProvider(
      server,
      _NoopClipboard(server),
      startMonitoring: false,
    );
    final settingsProvider = SettingsProvider(server);
    final viewProvider = ViewProvider();
    final shortcutService = ShortcutService();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(
            value: settingsProvider,
          ),
          ChangeNotifierProvider<ClipboardProvider>.value(
            value: clipboardProvider,
          ),
          ChangeNotifierProvider<ViewProvider>.value(value: viewProvider),
          ChangeNotifierProvider<ShortcutService>.value(value: shortcutService),
        ],
        child: const MaterialApp(home: SettingsWindowContent()),
      ),
    );

    // The settings engine's startup work, same call as main.dart.
    unawaited(clipboardProvider.refresh());
    await tester.pumpAndSettle();
    return clipboardProvider;
  }

  testWidgets('settings sidebar statistics reflect real server history',
      (tester) async {
    final server = _SharedServer(
      items: [
        _item('a', tags: const ['Favorites'], ai: const {'summary': 'x'}),
        _item('b', ai: const {'summary': 'y'}),
        _item('c'),
      ],
    );

    final provider = await bootSettingsEngine(tester, server);

    expect(provider.items, hasLength(3), reason: 'history must be loaded');
    expect(find.text('STATISTICS'), findsOneWidget);
    expect(find.text('3'), findsWidgets);
  });

  testWidgets('settings engine seeds starter tags exactly once',
      (tester) async {
    final server = _SharedServer(items: [_item('a')]);

    await bootSettingsEngine(tester, server);

    expect(server.createdTagNames, contains('Skills'));
    expect(
      server.createdTagNames.where((n) => n == 'Skills'),
      hasLength(1),
      reason: 'seeding must not duplicate a starter tag',
    );
  });

  testWidgets(
      'a repeated refresh in the settings engine does not duplicate tags',
      (tester) async {
    final server = _SharedServer(items: [_item('a')]);
    final provider = await bootSettingsEngine(tester, server);

    await provider.refresh();
    await tester.pumpAndSettle();

    expect(server.createdTagNames.where((n) => n == 'Skills'), hasLength(1));
  });

  testWidgets('two engines seeding concurrently do not duplicate a tag',
      (tester) async {
    // Both windows run their own engine and can seed at the same moment.
    final server = _SharedServer(items: [_item('a')]);
    final mainEngine = ClipboardProvider(
      server,
      _NoopClipboard(server),
      startMonitoring: false,
    );
    final settingsEngine = ClipboardProvider(
      server,
      _NoopClipboard(server),
      startMonitoring: false,
    );

    await Future.wait([
      mainEngine.refresh(),
      settingsEngine.refresh(),
    ]);
    await tester.pumpAndSettle();

    expect(
      server.createdTagNames.where((n) => n == 'Skills'),
      hasLength(1),
      reason: 'concurrent engines must not both create the same starter tag',
    );
  });
}
