import 'package:clipboard_manager/models/clipboard_group.dart';
import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/models/tag.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Server double whose tag collection can be changed from "another window",
/// which is exactly how the Settings engine publishes a new tag.
class _Server extends PocketBaseService {
  final List<Tag> store = [];
  int getTagsCalls = 0;
  int getItemsCalls = 0;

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
  }) async {
    getItemsCalls++;
    return [];
  }

  @override
  Future<List<Tag>> getTags() async {
    getTagsCalls++;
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

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a tag created in the Settings window becomes visible to the panel',
      () async {
    final server = _Server();
    final panel = ClipboardProvider(server, _FakeClipboard(server));

    await panel.loadTags();
    expect(panel.tags, isEmpty);

    // The Settings window (separate engine, separate provider) adds a tag.
    final settingsEngine = ClipboardProvider(server, _FakeClipboard(server));
    await settingsEngine.createTag('Skills', '#8B5CF6');
    expect(server.store.map((t) => t.name), contains('Skills'));

    // The panel has not seen it yet; it only learns on metadata refresh.
    expect(panel.tags, isEmpty);

    await panel.refreshMetadata();

    expect(
      panel.tags.map((t) => t.name),
      contains('Skills'),
      reason: 'the panel must pick up a tag created in the Settings engine',
    );
  });

  test('metadata refresh does not reload clipboard history', () async {
    final server = _Server();
    final panel = ClipboardProvider(server, _FakeClipboard(server));

    await panel.refresh();
    final itemsCallsAfterStartup = server.getItemsCalls;

    await panel.refreshMetadata();

    expect(
      server.getItemsCalls,
      itemsCallsAfterStartup,
      reason: 'focus refresh must not trigger another full history load',
    );
    expect(server.getTagsCalls, greaterThan(0));
  });

  test('metadata refresh picks up a renamed tag', () async {
    final server = _Server()
      ..store.add(
        Tag(
          id: 'tag_old',
          name: 'Skills',
          color: '#8B5CF6',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          userId: 'user',
        ),
      );
    final panel = ClipboardProvider(server, _FakeClipboard(server));
    await panel.loadTags();
    expect(panel.tags.single.name, 'Skills');

    // Renamed elsewhere.
    server.store[0] = Tag(
      id: 'tag_old',
      name: 'Expertise',
      color: '#8B5CF6',
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      userId: 'user',
    );

    await panel.refreshMetadata();

    expect(panel.tags.single.name, 'Expertise');
  });
}
