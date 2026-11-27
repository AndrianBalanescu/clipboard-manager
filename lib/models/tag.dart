import 'package:pocketbase/pocketbase.dart';

class Tag {
  final String id;
  final String name;
  final String color;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String userId;

  Tag({
    required this.id,
    required this.name,
    required this.color,
    required this.createdAt,
    required this.updatedAt,
    required this.userId,
  });

  factory Tag.fromRecord(RecordModel record) {
    // Dates - just use now, never parse
    final now = DateTime.now();
    
    return Tag(
      id: record.id,
      name: record.get<String>('name', ''),
      color: record.get<String>('color', '#2196F3'),
      createdAt: now,
      updatedAt: now,
      userId: record.get<String>('user', ''),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'color': color,
    };
  }

  Tag copyWith({
    String? id,
    String? name,
    String? color,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? userId,
  }) {
    return Tag(
      id: id ?? this.id,
      name: name ?? this.name,
      color: color ?? this.color,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      userId: userId ?? this.userId,
    );
  }
}

