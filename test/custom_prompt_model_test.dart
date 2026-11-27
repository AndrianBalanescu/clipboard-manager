import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/models/custom_prompt.dart';

void main() {
  final now = DateTime(2025, 1, 1, 12, 0, 0);

  CustomPrompt makePrompt({
    String id = '1',
    String userId = 'user1',
    String name = 'Summarize',
    String promptText = 'Summarize this text',
    String fieldName = 'summary',
    String responseFormat = 'json',
    bool enabled = true,
  }) {
    return CustomPrompt(
      id: id,
      userId: userId,
      name: name,
      promptText: promptText,
      fieldName: fieldName,
      responseFormat: responseFormat,
      enabled: enabled,
      createdAt: now,
      updatedAt: now,
    );
  }

  group('CustomPrompt', () {
    test('constructor stores all fields', () {
      final p = makePrompt();
      expect(p.id, '1');
      expect(p.userId, 'user1');
      expect(p.name, 'Summarize');
      expect(p.promptText, 'Summarize this text');
      expect(p.fieldName, 'summary');
      expect(p.responseFormat, 'json');
      expect(p.enabled, isTrue);
    });

    test('defaults responseFormat to json and enabled to true', () {
      final p = CustomPrompt(
        id: '2',
        userId: 'u',
        name: 'Tags',
        promptText: 'Extract tags',
        fieldName: 'tags',
        createdAt: now,
        updatedAt: now,
      );
      expect(p.responseFormat, 'json');
      expect(p.enabled, isTrue);
    });

    test('toJson serializes all fields except id/userId/timestamps', () {
      final p = makePrompt(
        name: 'Rate',
        promptText: 'Rate quality 1-10',
        fieldName: 'rating',
        responseFormat: 'markdown',
        enabled: false,
      );
      final json = p.toJson();
      expect(json, {
        'name': 'Rate',
        'prompt_text': 'Rate quality 1-10',
        'field_name': 'rating',
        'response_format': 'markdown',
        'enabled': false,
      });
      expect(json.length, 5);
    });

    test('toJson with defaults produces correct shape', () {
      final p = makePrompt();
      final json = p.toJson();
      expect(json['response_format'], 'json');
      expect(json['enabled'], true);
    });
  });
}