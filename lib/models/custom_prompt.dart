import 'package:pocketbase/pocketbase.dart';

class CustomPrompt {
  final String id;
  final String userId;
  final String name;
  final String promptText;
  final String fieldName;
  final String responseFormat; // 'json' or 'markdown'
  final bool enabled;
  final DateTime createdAt;
  final DateTime updatedAt;

  CustomPrompt({
    required this.id,
    required this.userId,
    required this.name,
    required this.promptText,
    required this.fieldName,
    this.responseFormat = 'json',
    this.enabled = true,
    required this.createdAt,
    required this.updatedAt,
  });

  factory CustomPrompt.fromRecord(RecordModel record) {
    return CustomPrompt(
      id: record.id,
      userId: record.get<String>('user', ''),
      name: record.get<String>('name', ''),
      promptText: record.get<String>('prompt_text', ''),
      fieldName: record.get<String>('field_name', ''),
      responseFormat: record.get<String>('response_format', 'json'),
      enabled: record.get<bool>('enabled', true),
      createdAt: DateTime.parse(record.get<String>('created', '')),
      updatedAt: DateTime.parse(record.get<String>('updated', '')),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'prompt_text': promptText,
      'field_name': fieldName,
      'response_format': responseFormat,
      'enabled': enabled,
    };
  }
}

