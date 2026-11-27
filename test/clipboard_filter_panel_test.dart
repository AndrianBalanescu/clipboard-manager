import 'package:clipboard_manager/models/clipboard_group.dart';
import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/models/tag.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:clipboard_manager/widgets/clipboard_filter_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Fake backing store that records what the UI asks the provider to persist.
class _FakePb extends PocketBaseService {
  _FakePb() : super();

  final List<Map<String, dynamic>> updates = [];
  final List<Tag> createdTags = [];
  List<Tag> tags = [];
  List<ClipboardGroup> groups = [];

  @override
  Future<void> initialize({String? url, String? dataDir}) async {}

  @override
  Future<List<Tag>> getTags() async => tags;

  @override
  Future<Tag> createTag(String name, String color) async {
    final tag = Tag(
      id: 'tag_${createdTags.length + 1}',
      name: name,
      color: color,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      userId: 'user',
    );
    createdTags.add(tag);
    tags = [...tags, tag];
    return tag;
  }

  @override
  Future<List<ClipboardGroup>> getGroups() async => groups;

  @override
  Future<ClipboardItem> updateClipboardItem(
    String id,
    Map<String, dynamic> data,
  ) async {
    updates.add({'id': id, ...data});
    final now = DateTime.now();
    return ClipboardItem(
      id: id,
      text: data['text'] as String? ?? 'updated',
      tagIds: (data['tag_ids'] as List?)?.cast<String>() ?? const [],
      groupId: data['group_id'] as String?,
      createdAt: now,
      updatedAt: now,
    );
  }

  @override
  Future<List<ClipboardItem>> getClipboardItems({
    int page = 1,
    int perPage = 200,
    String? filter,
    String? sort,
    String? search,
  }) async =>
      [];
}

class _FakeClipboard extends ClipboardService {
  _FakeClipboard(super.pb);

  @override
  void startMonitoring({Duration interval = const Duration(seconds: 1)}) {}

  @override
  Future<void> copyToClipboard(String content) async {}
}

ClipboardItem _image() => ClipboardItem(
      id: 'img_1',
      file: 'shot.png',
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

ClipboardItem _text() => ClipboardItem(
      id: 'txt_1',
      text: 'hello',
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<ClipboardProvider> buildProvider(_FakePb pb) async {
    final provider = ClipboardProvider(pb, _FakeClipboard(pb));
    await provider.loadTags();
    await provider.loadGroups();
    return provider;
  }

  Widget wrap(ClipboardProvider provider, Widget child) {
    return ChangeNotifierProvider<ClipboardProvider>.value(
      value: provider,
      child: MaterialApp(home: Scaffold(body: child)),
    );
  }

  testWidgets('filter panel exposes the image filter and applies it',
      (tester) async {
    final pb = _FakePb();
    final provider = await buildProvider(pb);

    await tester.pumpWidget(wrap(provider, const ClipboardFilterPanel()));
    await tester.pumpAndSettle();

    expect(find.text('Type'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Images'));
    await tester.pumpAndSettle();

    expect(provider.filterContentType, ContentTypeFilter.images);
    // The chosen filter actually selects the image clip and nothing else.
    expect(
      provider.items.isEmpty
          ? matchesContentTypeFilter(_image(), provider.filterContentType)
          : true,
      isTrue,
    );
    expect(
        matchesContentTypeFilter(_text(), provider.filterContentType), isFalse);
  });

  testWidgets('filter panel shows tag chips and selects one', (tester) async {
    final pb = _FakePb()
      ..tags = [
        Tag(
          id: 'tag_skills',
          name: 'Skills',
          color: '#3B82F6',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          userId: 'user',
        ),
      ];
    final provider = await buildProvider(pb);

    await tester.pumpWidget(wrap(provider, const ClipboardFilterPanel()));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(FilterChip, 'Skills'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilterChip, 'Skills'));
    await tester.pumpAndSettle();

    expect(provider.filterTagId, 'tag_skills');
  });

  testWidgets('create tag flow persists a new tag and filters by it',
      (tester) async {
    final pb = _FakePb();
    final provider = await buildProvider(pb);

    await tester.pumpWidget(wrap(provider, const ClipboardFilterPanel()));
    await tester.pumpAndSettle();

    expect(find.text('No tags yet. Create one to group clips such as Skills.'),
        findsOneWidget);

    await tester.tap(find.text('Create your first tag'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Skills');
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();

    expect(pb.createdTags, hasLength(1));
    expect(pb.createdTags.single.name, 'Skills');
    expect(provider.tags.map((t) => t.name), contains('Skills'));
    expect(provider.filterTagId, pb.createdTags.single.id);
  });

  testWidgets('duplicate tag names are rejected in the create dialog',
      (tester) async {
    final pb = _FakePb()
      ..tags = [
        Tag(
          id: 'tag_existing',
          name: 'Ideas',
          color: '#3B82F6',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          userId: 'user',
        ),
      ];
    final provider = await buildProvider(pb);

    await tester.pumpWidget(wrap(provider, const ClipboardFilterPanel()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('New tag'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '  ideas ');
    await tester.pumpAndSettle();

    expect(find.text('A tag with this name already exists.'), findsOneWidget);
    final createButton = tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, 'Create'));
    expect(createButton.onPressed, isNull);
    expect(pb.createdTags, isEmpty);
  });

  testWidgets('workspace chips appear and select a group filter',
      (tester) async {
    final pb = _FakePb()
      ..groups = [
        ClipboardGroup(
          id: 'grp_1',
          name: 'Client Work',
          color: '#10B981',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          userId: 'user',
        ),
      ];
    final provider = await buildProvider(pb);

    await tester.pumpWidget(wrap(provider, const ClipboardFilterPanel()));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilterChip, 'Client Work'));
    await tester.pumpAndSettle();

    expect(provider.filterGroupId, 'grp_1');
  });
}
