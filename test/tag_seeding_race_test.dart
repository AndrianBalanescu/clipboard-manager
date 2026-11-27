import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/models/tag.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Simulates a slow tag collection with an artificial delay and returns
/// whatever the store contains when the response is built.
class _SlowTagPb extends PocketBaseService {
  final List<Tag> store = [];
  int getTagsCalls = 0;
  Duration tagDelay = const Duration(milliseconds: 5);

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
    getTagsCalls++;
    // Snapshot at response time, like a real server read.
    final snapshot = List<Tag>.of(store);
    await Future<void>.delayed(tagDelay);
    return snapshot;
  }

  @override
  Future<Tag> createTag(String name, String color) async {
    final tag = Tag(
      id: 'tag_${store.length + 1}',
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

  test('refresh publishes starter tags even with a slow tag backend', () async {
    final pb = _SlowTagPb();
    final provider = ClipboardProvider(pb, _FakeClipboard(pb));

    await provider.refresh();

    final names = provider.tags.map((t) => t.name).toList();
    expect(
      names,
      containsAll(kDefaultTags.keys),
      reason: 'starter tags must survive the startup refresh',
    );
    expect(provider.favoritesTagId, isNotNull);
  });

  test('refresh does not issue concurrent duplicate tag fetches', () async {
    final pb = _SlowTagPb();
    final provider = ClipboardProvider(pb, _FakeClipboard(pb));

    await provider.refresh();

    // Two fetches are legitimate: one to check existing tags, one to reload
    // after seeding. What must not happen is a parallel pair whose slower
    // response overwrites the seeded list.
    expect(pb.getTagsCalls, lessThanOrEqualTo(2));
    expect(provider.tags.map((t) => t.name), contains('Skills'));
  });

  test('seeding is idempotent across repeated refreshes', () async {
    final pb = _SlowTagPb();
    final provider = ClipboardProvider(pb, _FakeClipboard(pb));

    await provider.refresh();
    final afterFirst = provider.tags.length;

    await provider.refresh();

    expect(provider.tags.length, afterFirst);
    expect(
      pb.store.where((t) => t.name == 'Skills'),
      hasLength(1),
      reason: 'repeated refreshes must not duplicate starter tags',
    );
  });
}
