import 'package:pocketbase/pocketbase.dart';

class ClipboardGroup {
  final String id;
  final String name;
  final String description;
  final String color;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String userId;

  ClipboardGroup({
    required this.id,
    required this.name,
    this.description = '',
    required this.color,
    required this.createdAt,
    required this.updatedAt,
    required this.userId,
  });

  factory ClipboardGroup.fromRecord(RecordModel record) {
    final now = DateTime.now();
    return ClipboardGroup(
      id: record.id,
      name: record.get<String>('name', ''),
      description: record.get<String>('description', ''),
      color: record.get<String>('color', '#2196F3'),
      createdAt: now,
      updatedAt: now,
      userId: record.get<String>('user', ''),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'description': description,
      'color': color,
    };
  }

  ClipboardGroup copyWith({
    String? id,
    String? name,
    String? description,
    String? color,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? userId,
  }) {
    return ClipboardGroup(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      color: color ?? this.color,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      userId: userId ?? this.userId,
    );
  }
}