import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:pocketbase/pocketbase.dart';

void main() {
  group('ClipboardItem', () {
    final now = DateTime(2025, 1, 1, 12, 0, 0);

    ClipboardItem makeItem({
      String? text,
      String? content,
      Map<String, dynamic>? ai,
      List<String>? tags,
      List<String>? tagIds,
      List<String>? copiedAt,
      String? groupId,
    }) {
      return ClipboardItem(
        id: '1',
        text: text,
        content: content,
        createdAt: now,
        updatedAt: now,
        ai: ai,
        tags: tags,
        tagIds: tagIds,
        copiedAt: copiedAt,
        groupId: groupId,
      );
    }

    group('displayContent', () {
      test('prefers text over content', () {
        final item = makeItem(text: 'hello', content: 'world');
        expect(item.displayContent, 'hello');
      });

      test('falls back to content when text is null', () {
        final item = makeItem(content: 'world');
        expect(item.displayContent, 'world');
      });

      test('returns empty string when both null', () {
        final item = makeItem();
        expect(item.displayContent, '');
      });
    });

    group('AI getters', () {
      test('aiTags returns list from ai map', () {
        final item = makeItem(ai: {
          'tags': ['code', 'url']
        });
        expect(item.aiTags, ['code', 'url']);
      });

      test('aiTags returns empty list when missing', () {
        final item = makeItem();
        expect(item.aiTags, isEmpty);
      });

      test('summary returns string from ai map', () {
        final item = makeItem(ai: {'summary': 'A short summary'});
        expect(item.summary, 'A short summary');
      });

      test('summary returns null when missing', () {
        final item = makeItem();
        expect(item.summary, isNull);
      });

      test('labels parses list', () {
        final item = makeItem(ai: {
          'labels': ['a', 'b']
        });
        expect(item.labels, ['a', 'b']);
      });

      test('labels parses comma-separated string', () {
        final item = makeItem(ai: {'labels': 'a, b, c'});
        expect(item.labels, ['a', 'b', 'c']);
      });

      test('labels returns empty when missing', () {
        final item = makeItem();
        expect(item.labels, isEmpty);
      });

      test('rating returns string', () {
        final item = makeItem(ai: {'rating': '5/10'});
        expect(item.rating, '5/10');
      });

      test('qualityScore parses int', () {
        final item = makeItem(ai: {'quality_score': 8});
        expect(item.qualityScore, 8);
      });

      test('qualityScore parses double', () {
        final item = makeItem(ai: {'quality_score': 7.9});
        expect(item.qualityScore, 7);
      });

      test('qualityScore parses string', () {
        final item = makeItem(ai: {'quality_score': '6'});
        expect(item.qualityScore, 6);
      });

      test('qualityScore returns null when missing', () {
        final item = makeItem();
        expect(item.qualityScore, isNull);
      });

      test('hasAiAnalysis is true when ai has data', () {
        final item = makeItem(ai: {'summary': 'x'});
        expect(item.hasAiAnalysis, isTrue);
      });

      test('hasAiAnalysis is false when ai is empty', () {
        final item = makeItem();
        expect(item.hasAiAnalysis, isFalse);
      });
    });

    group('defaults', () {
      test('lists default to empty', () {
        final item = ClipboardItem(
          id: '1',
          createdAt: now,
          updatedAt: now,
        );
        expect(item.copiedAt, isEmpty);
        expect(item.tags, isEmpty);
        expect(item.tagIds, isEmpty);
        expect(item.ai, isEmpty);
      });
    });

    group('copyWith', () {
      test('updates only specified fields', () {
        final item = makeItem(text: 'hello', tags: ['a']);
        final updated = item.copyWith(text: 'world', tags: ['b', 'c']);
        expect(updated.text, 'world');
        expect(updated.tags, ['b', 'c']);
        expect(updated.id, '1');
      });

      test('preserves unspecified fields', () {
        final item = makeItem(
          text: 'hello',
          ai: {'summary': 's'},
          tagIds: ['t1'],
        );
        final updated = item.copyWith(text: 'bye');
        expect(updated.ai, {'summary': 's'});
        expect(updated.tagIds, ['t1']);
      });
    });

    group('toJson', () {
      test('serializes all populated fields', () {
        final item = makeItem(
          text: 'hello',
          tags: ['a', 'b'],
          tagIds: ['t1'],
          ai: {'summary': 's'},
        );
        final json = item.toJson();
        expect(json['text'], 'hello');
        expect(json['tags'], ['a', 'b']);
        expect(json['tags_relation'], ['t1']);
        expect(json['ai'], {'summary': 's'});
      });

      test('omits null/empty fields', () {
        final item = makeItem();
        final json = item.toJson();
        expect(json.containsKey('text'), isFalse);
        expect(json.containsKey('content'), isFalse);
        expect(json.containsKey('tags'), isFalse);
        expect(json.containsKey('ai'), isFalse);
      });

      test(
          'always serializes tags_relation and group so clears reach the server',
          () {
        // Regression: omitting empty values made "remove the last tag" and
        // "unfile from workspace" silent no-ops — the stale tag/group stayed
        // attached on the server.
        final cleared = makeItem(tagIds: const [], groupId: null).toJson();
        expect(cleared.containsKey('tags_relation'), isTrue);
        expect(cleared['tags_relation'], isEmpty);
        expect(cleared.containsKey('group'), isTrue);
        expect(cleared['group'], isNull);
      });

      test('serializes a group assignment', () {
        final json = makeItem(groupId: 'grp_1').toJson();
        expect(json['group'], 'grp_1');
      });
    });

    // -----------------------------------------------------------------
    // copied_at corruption regression tests
    //
    // The PocketBase hooks historically double-encoded the copied_at json
    // field into char-code arrays (e.g. [91, 34, 50, ...] = '["2026-..."]'),
    // which made the card badge show inflated counts (33/59/174 instead of
    // 3). These tests pin the defensive client-side parsing.
    // -----------------------------------------------------------------
    group('copied_at corruption defense (fromRecord)', () {
      RecordModel corruptRecord(List<dynamic> copiedAt) => RecordModel({
            'id': 'corr-1',
            'text': 'hello',
            'copied_at': copiedAt,
            'created_at': '2026-09-13 21:00:00.000Z',
            'updated_at': '2026-09-13 21:00:00.000Z',
          });

      test('filters char-code debris out of a fully corrupted array', () {
        // '["2026-09-10T23:25:50.094Z"]' stored as char codes
        final codes = '["2026-09-10T23:25:50.094Z"]'.codeUnits;
        final item = ClipboardItem.fromRecord(corruptRecord(codes));
        expect(item.copiedAt, isEmpty); // garbage only → no fake copies
      });

      test('keeps real timestamps from a mixed corrupted array', () {
        final codes = '["2026-08-26T03:04:18.694Z"]'.codeUnits;
        final item = ClipboardItem.fromRecord(corruptRecord([
          ...codes,
          '0', // stray noise the old corruption left behind
          '2026-09-10T18:33:15.175240',
          '2026-09-13T21:22:10.163863',
        ]));
        expect(item.copiedAt.length, 2);
        expect(item.copiedAt, contains('2026-09-13T21:22:10.163863'));
        expect(item.copiedAt, isNot(contains(anyOf('0', '91', '34'))));
      });

      test('preserves a healthy array untouched', () {
        final healthy = [
          '2026-09-10T23:38:23.108Z',
          '2026-09-10T18:38:26.058250',
          '2026-09-13T21:22:21.741972',
        ];
        final item = ClipboardItem.fromRecord(corruptRecord(healthy));
        expect(item.copiedAt, healthy);
        expect(item.copiedAt.length, 3); // badge must show 3, not more
      });

      test('unparseable string entries are dropped', () {
        final item = ClipboardItem.fromRecord(corruptRecord([
          'not-a-date',
          '2026-09-13T21:23:11.265424',
        ]));
        expect(item.copiedAt, ['2026-09-13T21:23:11.265424']);
      });
    });
  });
}
