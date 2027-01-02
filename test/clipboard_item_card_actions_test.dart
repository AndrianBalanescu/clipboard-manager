import 'package:clipboard_manager/models/clipboard_group.dart';
import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/models/todo_item.dart';
import 'package:clipboard_manager/models/tag.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:clipboard_manager/providers/settings_provider.dart';
import 'package:clipboard_manager/providers/todo_provider.dart';
import 'package:clipboard_manager/providers/snippet_provider.dart';
import 'package:clipboard_manager/models/snippet.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:clipboard_manager/widgets/clipboard_item_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePb extends PocketBaseService {
  List<Tag> tags = [];
  List<ClipboardGroup> groups = [];
  final List<Map<String, dynamic>> itemUpdates = [];
  final List<Map<String, dynamic>> groupSets = [];
  final List<Tag> createdTags = [];

  @override
  Future<void> initialize({String? url, String? dataDir}) async {}

  @override
  Future<List<Tag>> getTags() async => tags;

  @override
  Future<Tag> createTag(String name, String color) async {
    final tag = Tag(
      id: 'created_${createdTags.length + 1}',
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
  Future<void> setItemGroup(String itemId, String? groupId) async {
    groupSets.add({'id': itemId, 'group': groupId});
  }

  @override
  Future<ClipboardItem> updateClipboardItem(
    String id,
    Map<String, dynamic> data,
  ) async {
    itemUpdates.add({'id': id, ...data});
    final now = DateTime.now();
    return ClipboardItem(
      id: id,
      text: 'text',
      tagIds: (data['tag_ids'] as List?)?.cast<String>() ?? const [],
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

  final List<Map<String, dynamic>> todoCreates = [];
  final List<Map<String, dynamic>> snippetCreates = [];

  @override
  Future<Snippet> createSnippet({
    required String title,
    required String content,
    String category = 'General',
    String? shortcut,
  }) async {
    snippetCreates.add({'title': title, 'content': content});
    return Snippet(id: 'snip_1', title: title, content: content);
  }

  @override
  Future<TodoItem> createTodo({
    required String title,
    String content = '',
    TodoStatus status = TodoStatus.open,
    DateTime? dueAt,
    int priority = 0,
    double? sortOrder,
    String? clipId,
  }) async {
    todoCreates.add({
      'title': title,
      'content': content,
      'clip_id': clipId,
    });
    final now = DateTime.now();
    return TodoItem(
      id: 'todo_${todoCreates.length}',
      title: title,
      content: content,
      clipId: clipId,
      createdAt: now,
      updatedAt: now,
    );
  }
}

class _FakeClipboard extends ClipboardService {
  _FakeClipboard(super.pb);

  @override
  void startMonitoring({Duration interval = const Duration(seconds: 1)}) {}

  @override
  Future<void> copyToClipboard(String content) async {}
}

Tag _tag(String id, String name) => Tag(
      id: id,
      name: name,
      color: '#3B82F6',
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      userId: 'user',
    );

ClipboardItem _item({
  List<String> tagIds = const [],
  String? groupId,
  String text = 'clipboard text',
}) {
  final now = DateTime.now();
  return ClipboardItem(
    id: 'item_1',
    text: text,
    tagIds: tagIds,
    groupId: groupId,
    createdAt: now,
    updatedAt: now,
  );
}

/// Opens the card's tag menu.
///
/// The menu route needs a frame plus its entrance animation before its items
/// exist in the tree, so a single pumpAndSettle can return too early.
Future<void> _openTagMenu(WidgetTester tester) async {
  await tester.tap(find.byType(PopupMenuButton<String>).first);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

Future<void> _openGroupMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Move to workspace'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<ClipboardProvider> providerFor(_FakePb pb, ClipboardItem item) async {
    final provider = ClipboardProvider(pb, _FakeClipboard(pb));
    provider.items.clear();
    provider.items.add(item);
    await provider.loadTags();
    await provider.loadGroups();
    return provider;
  }

  Widget wrap(_FakePb pb, ClipboardProvider provider, ClipboardItem item) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<SettingsProvider>(
          create: (_) => SettingsProvider(pb),
        ),
        ChangeNotifierProvider<ClipboardProvider>.value(value: provider),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            height: 260,
            child: ClipboardItemCard(
              item: item,
              isGridView: true,
              onCopy: () {},
              onDetail: () {},
              onEdit: () {},
              onDelete: () {},
            ),
          ),
        ),
      ),
    );
  }

  /// Same card, mounted under a TodoProvider (the real app tree always has one).
  Widget wrapWithTodos(
    _FakePb pb,
    ClipboardProvider provider,
    ClipboardItem item,
  ) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<SettingsProvider>(
          create: (_) => SettingsProvider(pb),
        ),
        ChangeNotifierProvider<ClipboardProvider>.value(value: provider),
        ChangeNotifierProvider<TodoProvider>(
          create: (_) => TodoProvider(pb),
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            height: 260,
            child: ClipboardItemCard(
              item: item,
              isGridView: true,
              onCopy: () {},
              onDetail: () {},
              onEdit: () {},
              onDelete: () {},
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('card tag menu assigns an existing tag', (tester) async {
    final pb = _FakePb()..tags = [_tag('tag_skills', 'Skills')];
    final item = _item();
    final provider = await providerFor(pb, item);

    await tester.pumpWidget(wrap(pb, provider, item));
    await tester.pumpAndSettle();

    await _openTagMenu(tester);
    await tester.tap(find.byType(PopupMenuItem<String>).first);
    await tester.pumpAndSettle();

    expect(pb.itemUpdates, hasLength(1));
    expect(pb.itemUpdates.single['tags_relation'], contains('tag_skills'));
  });

  testWidgets('card tag menu can create and immediately apply a new tag',
      (tester) async {
    final pb = _FakePb();
    final item = _item();
    final provider = await providerFor(pb, item);

    await tester.pumpWidget(wrap(pb, provider, item));
    await tester.pumpAndSettle();

    await _openTagMenu(tester);
    await tester.tap(find.text('New tag...'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Skills');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();

    expect(pb.createdTags.single.name, 'Skills');
    expect(pb.itemUpdates, hasLength(1));
    expect(
      pb.itemUpdates.single['tags_relation'],
      contains(pb.createdTags.single.id),
    );
  });

  testWidgets('card workspace menu moves the clip and shows the assigned state',
      (tester) async {
    final pb = _FakePb()
      ..groups = [
        ClipboardGroup(
          id: 'grp_work',
          name: 'Client Work',
          color: '#10B981',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          userId: 'user',
        ),
      ];
    final item = _item();
    final provider = await providerFor(pb, item);

    await tester.pumpWidget(wrap(pb, provider, item));
    await tester.pumpAndSettle();

    await _openGroupMenu(tester);
    expect(find.text('Move to workspace'), findsOneWidget);
    await tester.tap(find.text('Client Work'));
    await tester.pumpAndSettle();

    expect(pb.groupSets, hasLength(1));
    expect(pb.groupSets.single['id'], 'item_1');
    expect(pb.groupSets.single['group'], 'grp_work');
  });

  testWidgets('card shows an active tag icon when a tag is assigned',
      (tester) async {
    final pb = _FakePb()..tags = [_tag('tag_skills', 'Skills')];
    final item = _item(tagIds: const ['tag_skills']);
    final provider = await providerFor(pb, item);

    await tester.pumpWidget(wrap(pb, provider, item));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.label), findsOneWidget);
    expect(find.byIcon(Icons.label_outline), findsNothing);
  });

  testWidgets('card footer action buttons have uniform width and even spacing',
      (tester) async {
    final pb = _FakePb();
    // JSON content, because the Dev Tools button is only offered when a
    // transform actually applies to the text (plain prose hides it).
    final item = _item(text: '{"id": 1, "name": "x"}');
    final provider = await providerFor(pb, item);

    await tester.pumpWidget(wrap(pb, provider, item));
    await tester.pumpAndSettle();

    // Right-hand footer icons in order: Tag, Workspace, Dev Tools, Quick Actions, Edit, Delete
    final orderedIcons = [
      Icons.label_outline,
      Icons.folder_outlined,
      Icons.auto_fix_high_rounded,
      Icons.bolt_rounded,
      Icons.edit_outlined,
      Icons.delete_outline,
    ];

    final centers = <double>[];
    for (final icon in orderedIcons) {
      final finder = find.byIcon(icon);
      expect(finder, findsOneWidget, reason: 'Footer should show $icon');
      centers.add(tester.getCenter(finder).dx);
    }

    // Every adjacent pair of right-side footer buttons must have the exact same
    // center-to-center horizontal step (20px cell + 2px gap = 22px).
    final firstStep = centers[1] - centers[0];
    expect(firstStep, closeTo(22.0, 0.5));
    for (int i = 1; i < centers.length - 1; i++) {
      final step = centers[i + 1] - centers[i];
      expect(
        step,
        closeTo(firstStep, 0.5),
        reason: 'Spacing between button $i and ${i + 1} must be uniform',
      );
    }
  });

  // Both view modes: grid cells are 20px with 6px card padding, list cells are
  // 22px with 8px padding, so the right inset differs (≈6px vs ≈13px) and each
  // mode has to be checked on its own.
  for (final isGridView in [true, false]) {
    final mode = isGridView ? 'grid' : 'list';
    testWidgets('footer action buttons are pinned to the right edge ($mode)',
        (tester) async {
      final pb = _FakePb();
      // Plain prose: no Dev Tools, so this is the exact layout from the bug
      // report where the buttons floated in the middle of the footer.
      final item = _item(text: 'plain prose with no transform at all');
      final provider = await providerFor(pb, item);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<SettingsProvider>(
              create: (_) => SettingsProvider(pb),
            ),
            ChangeNotifierProvider<ClipboardProvider>.value(value: provider),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                // Wide card: the bug only showed when there was free space to
                // split between the date's Flexible and the Spacer.
                width: 600,
                height: 260,
                child: ClipboardItemCard(
                  item: item,
                  isGridView: isGridView,
                  onCopy: () {},
                  onDetail: () {},
                  onEdit: () {},
                  onDelete: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final cardRight = tester.getRect(find.byType(ClipboardItemCard)).right;
      final deleteRight =
          tester.getRect(find.byIcon(Icons.delete_outline)).right;
      final tagLeft = tester.getRect(find.byIcon(Icons.label_outline)).left;

      // Delete sits inside the card's right padding — not a third of the way
      // in, which is what Flexible + Spacer produced.
      expect(cardRight - deleteRight, lessThan(14),
          reason: '$mode footer must end at the card edge');
      // And the group starts in the right-hand portion of the card.
      expect(tagLeft, greaterThan(cardRight * 0.5));
    });
  }

  testWidgets('footer does not overflow at narrow card widths', (tester) async {
    // The alignment fix replaced Flexible+Spacer with one Expanded, which now
    // takes all the free space. At narrow widths the date must ellipsize
    // instead of pushing the buttons out of the card.
    for (final isGridView in [true, false]) {
      for (final width in [120.0, 160.0, 220.0, 300.0, 420.0]) {
        final pb = _FakePb();
        final item = _item(text: 'plain prose text that is fairly long to force '
            'the date to ellipsize at small widths');
        final provider = await providerFor(pb, item);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<SettingsProvider>(
                create: (_) => SettingsProvider(pb),
              ),
              ChangeNotifierProvider<ClipboardProvider>.value(value: provider),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: width,
                  height: 260,
                  child: ClipboardItemCard(
                    item: item,
                    isGridView: isGridView,
                    onCopy: () {},
                    onDetail: () {},
                    onEdit: () {},
                    onDelete: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester.takeException(),
          isNull,
          reason: 'card width $width must not overflow the footer',
        );
      }
    }
  });

  testWidgets('Dev Tools button is hidden when no transform applies',
      (tester) async {
    final pb = _FakePb();
    final item = _item(text: 'just some plain prose about 51,200 lb');
    final provider = await providerFor(pb, item);

    await tester.pumpWidget(wrap(pb, provider, item));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.auto_fix_high_rounded), findsNothing);
    // The rest of the footer still renders.
    expect(find.byIcon(Icons.bolt_rounded), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);
  });

  testWidgets('Dev Tools button appears for a JWT clip', (tester) async {
    final pb = _FakePb();
    // Header {"alg":"HS256","typ":"JWT"} / payload {"sub":"1234567890",
    // "name":"John Doe","iat":1516239022} / dummy signature.
    final item = _item(
      text: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.'
          'eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIiwiaWF0IjoxNTE2MjM5MDIyfQ.'
          'SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c',
    );
    final provider = await providerFor(pb, item);

    await tester.pumpWidget(wrap(pb, provider, item));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.auto_fix_high_rounded), findsOneWidget);
  });

  testWidgets('tag menu Add to TODO files the clip without opening it',
      (tester) async {
    final pb = _FakePb();
    final item = _item(text: 'tag menu todo\nsecond line');
    final provider = await providerFor(pb, item);

    await tester.pumpWidget(wrapWithTodos(pb, provider, item));
    await tester.pumpAndSettle();

    await _openTagMenu(tester);
    expect(find.text('Add to TODO'), findsOneWidget);
    await tester.tap(find.text('Add to TODO'));
    await tester.pumpAndSettle();

    expect(pb.todoCreates, hasLength(1));
    expect(pb.todoCreates.single['title'], 'tag menu todo');
    expect(pb.todoCreates.single['content'], 'tag menu todo\nsecond line');
    expect(pb.todoCreates.single['clip_id'], 'item_1');
  });

  testWidgets('tag menu Save as Snippet stores the clip text', (tester) async {
    final pb = _FakePb();
    final item = _item(text: 'reusable signature text');
    final provider = await providerFor(pb, item);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>(
            create: (_) => SettingsProvider(pb),
          ),
          ChangeNotifierProvider<ClipboardProvider>.value(value: provider),
          ChangeNotifierProvider<SnippetProvider>(
            create: (_) => SnippetProvider(pb),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 260,
              child: ClipboardItemCard(
                item: item,
                isGridView: true,
                onCopy: () {},
                onDetail: () {},
                onEdit: () {},
                onDelete: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _openTagMenu(tester);
    expect(find.text('Save as Snippet'), findsOneWidget);
    await tester.tap(find.text('Save as Snippet'));
    await tester.pumpAndSettle();

    expect(pb.snippetCreates, hasLength(1));
    expect(pb.snippetCreates.single['content'], 'reusable signature text');
  });

  testWidgets('tag menu Add to TODO reports a missing provider, not a crash',
      (tester) async {
    final pb = _FakePb();
    final item = _item(text: 'plain text');
    final provider = await providerFor(pb, item);

    // wrap() omits the TodoProvider on purpose (older widget trees).
    await tester.pumpWidget(wrap(pb, provider, item));
    await tester.pumpAndSettle();

    await _openTagMenu(tester);
    await tester.tap(find.text('Add to TODO'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('TODO list unavailable in this window'), findsOneWidget);
    expect(pb.todoCreates, isEmpty);
  });

  testWidgets('tag menu Save as Snippet refuses an image-only clip',
      (tester) async {
    final pb = _FakePb();
    final now = DateTime.now();
    final item = ClipboardItem(
      id: 'item_img',
      file: 'shot.png',
      createdAt: now,
      updatedAt: now,
    );
    final provider = await providerFor(pb, item);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>(
            create: (_) => SettingsProvider(pb),
          ),
          ChangeNotifierProvider<ClipboardProvider>.value(value: provider),
          ChangeNotifierProvider<SnippetProvider>(
            create: (_) => SnippetProvider(pb),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 260,
              child: ClipboardItemCard(
                item: item,
                isGridView: true,
                onCopy: () {},
                onDetail: () {},
                onEdit: () {},
                onDelete: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _openTagMenu(tester);
    await tester.tap(find.text('Save as Snippet'));
    await tester.pumpAndSettle();

    expect(pb.snippetCreates, isEmpty);
    expect(find.text('Snippets store text only. Images stay in history.'),
        findsOneWidget);
  });
}
