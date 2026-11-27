import 'package:pocketbase/pocketbase.dart';

/// A permanent snippet stored in the `snippets` collection.
///
/// Unlike clipboard items which are transient history, snippets are
/// user-curated reusable text fragments — templates, code blocks, signatures,
/// commonly pasted URLs, etc. This is the "Smart Snippets" feature that
/// NanoClip validated and Maccy users requested (#1424).
class Snippet {
  static const _absent = Object(); // sentinel: marker for "not passed"

  final String id;
  final String title;
  final String content;
  final String category;
  final String? shortcut;

  Snippet({
    required this.id,
    required this.title,
    required this.content,
    this.category = 'General',
    this.shortcut,
  });

  factory Snippet.fromRecord(RecordModel record) {
    return Snippet(
      id: record.id,
      title: record.get<String>('title', ''),
      content: record.get<String>('content', ''),
      category: record.get<String>('category', 'General'),
      shortcut: record.get<String>('shortcut', ''),
    );
  }

  Snippet copyWith({
    String? id,
    String? title,
    String? content,
    String? category,
    Object? shortcut = _absent,
  }) {
    return Snippet(
      id: id ?? this.id,
      title: title ?? this.title,
      content: content ?? this.content,
      category: category ?? this.category,
      shortcut: identical(shortcut, _absent) ? this.shortcut : shortcut as String?,
    );
  }
}