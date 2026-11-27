import 'package:clipboard_manager/models/tag.dart';
import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:flutter_test/flutter_test.dart';

Tag _tag(String id, String name) => Tag(
      id: id,
      name: name,
      color: '#3B82F6',
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      userId: 'user',
    );

void main() {
  group('default tag seeding', () {
    test('creates every default tag on an empty store', () async {
      final created = <String>[];
      final store = <Tag>[];

      final favoritesId = await ensureDefaultTags(
        fetchTags: () async => List.of(store),
        createTag: (name, color) async {
          created.add(name);
          final tag = _tag('id_$name', name);
          store.add(tag);
          return tag;
        },
      );

      expect(created, kDefaultTags.keys.toList());
      expect(created, contains('Skills'));
      expect(favoritesId, 'id_Favorites');
      expect(store.map((t) => t.name), containsAll(kDefaultTags.keys));
    });

    test('reuses existing tags case-insensitively and does not duplicate',
        () async {
      final created = <String>[];
      final store = <Tag>[
        _tag('existing_fav', 'favorites'),
        _tag('existing_skills', '  SKILLS '),
      ];

      final favoritesId = await ensureDefaultTags(
        fetchTags: () async => List.of(store),
        createTag: (name, color) async {
          created.add(name);
          final tag = _tag('id_$name', name);
          store.add(tag);
          return tag;
        },
      );

      expect(created, isNot(contains('Favorites')));
      expect(created, isNot(contains('Skills')));
      expect(created, contains('Ideas'));
      expect(created, contains('References'));
      expect(favoritesId, 'existing_fav');
      expect(
        store.where((t) => t.name.trim().toLowerCase() == 'skills'),
        hasLength(1),
      );
    });

    test('a single creation failure does not prevent the other tags', () async {
      final store = <Tag>[];

      final favoritesId = await ensureDefaultTags(
        fetchTags: () async => List.of(store),
        createTag: (name, color) async {
          if (name == 'Ideas') throw Exception('boom');
          final tag = _tag('id_$name', name);
          store.add(tag);
          return tag;
        },
      );

      expect(store.map((t) => t.name), contains('Skills'));
      expect(store.map((t) => t.name), contains('References'));
      expect(store.map((t) => t.name), isNot(contains('Ideas')));
      expect(favoritesId, 'id_Favorites');
    });
  });
}
