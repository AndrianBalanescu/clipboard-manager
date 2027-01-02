import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:file_selector/file_selector.dart';
import '../models/clipboard_item.dart';
import '../models/tag.dart';
import '../models/todo_item.dart';
import '../services/pocketbase_service.dart';

/// Result of an import operation
class ImportResult {
  final int imported;
  final int skipped;
  final List<String> errors;
  final int todosImported;

  ImportResult({
    required this.imported,
    required this.skipped,
    required this.errors,
    this.todosImported = 0,
  });
}

/// Handles export and import of clipboard history as JSON files.
class ExportImportService {
  final PocketBaseService _pocketBaseService;

  ExportImportService(this._pocketBaseService);

  /// Export clipboard items and tags to a JSON file.
  /// Returns the file path if successful.
  ///
  /// [todos] is optional so callers that do not have a todo list yet keep
  /// working; when supplied the tasks are written under `todos`, alongside the
  /// clips and tags. The export version stays 1 because the key is additive —
  /// older importers ignore it and older files simply have no `todos`.
  Future<String?> exportToFile(
    List<ClipboardItem> items,
    List<Tag> tags, {
    List<TodoItem> todos = const [],
  }) async {
    try {
      final now = DateTime.now();
      final dateStr = '${now.year}-${_pad(now.month)}-${_pad(now.day)}';
      final defaultName = 'clipboard_export_$dateStr.json';

      // Build export data first
      final exportData = {
        'version': 1,
        'exported_at': now.toIso8601String(),
        'items': items.map((item) => {
          if (item.text != null) 'text': item.text,
          if (item.content != null) 'content': item.content,
          if (item.file != null) 'file': item.file,
          if (item.json != null && item.json!.isNotEmpty) 'json': item.json,
          if (item.tags.isNotEmpty) 'tags': item.tags,
          if (item.tagIds.isNotEmpty) 'tag_ids': item.tagIds,
          if (item.ai.isNotEmpty) 'ai': item.ai,
          'copied_at': item.copiedAt,
          'created_at': item.createdAt.toIso8601String(),
          'updated_at': item.updatedAt.toIso8601String(),
        }).toList(),
        'tags': tags.map((tag) => {
          'name': tag.name,
          'color': tag.color,
        }).toList(),
        if (todos.isNotEmpty)
          'todos': todos.map((todo) => todo.toExportJson()).toList(),
      };

      final jsonStr = const JsonEncoder.withIndent('  ').convert(exportData);

      // Open save dialog — getSaveLocation returns a FileSaveLocation? (file path)
      final saveLocation = await getSaveLocation(
        suggestedName: defaultName,
        acceptedTypeGroups: [
          const XTypeGroup(
            label: 'Clipboard Export (JSON)',
            extensions: ['json'],
            mimeTypes: ['application/json'],
          ),
        ],
      );

      if (saveLocation == null) return null; // User cancelled

      final file = File(saveLocation.path);
      await file.writeAsString(jsonStr, flush: true);

      debugPrint(
          '✅ Exported ${items.length} items + ${tags.length} tags + '
          '${todos.length} todos to ${saveLocation.path}');
      return saveLocation.path;
    } catch (e) {
      debugPrint('❌ Export failed: $e');
      rethrow;
    }
  }

  /// Import clipboard items and tags from a JSON file.
  Future<ImportResult> importFromFile() async {
    try {
      final files = await openFiles(
        acceptedTypeGroups: [
          const XTypeGroup(
            label: 'Clipboard Export (JSON)',
            extensions: ['json'],
            mimeTypes: ['application/json'],
          ),
        ],
      );

      if (files.isEmpty) {
        return ImportResult(imported: 0, skipped: 0, errors: []);
      }

      // openFiles returns List<XFile>, read from the first
      final xFile = files.first;
      final jsonStr = await xFile.readAsString();
      final data = jsonDecode(jsonStr) as Map<String, dynamic>;

      final version = data['version'] as int?;
      if (version == null || version < 1) {
        return ImportResult(
          imported: 0,
          skipped: 0,
          errors: ['Unsupported export format version: $version'],
        );
      }

      int imported = 0;
      int skipped = 0;
      int todosImported = 0;
      final errors = <String>[];

      // Import tags first
      final importedTags = data['tags'] as List<dynamic>? ?? [];
      for (final tagData in importedTags) {
        try {
          final name = tagData['name'] as String;
          final color = tagData['color'] as String? ?? '#808080';
          await _pocketBaseService.createTag(name, color);
          imported++;
        } catch (e) {
          errors.add('Tag import error: $e');
          skipped++;
        }
      }

      // Import items
      final importedItems = data['items'] as List<dynamic>? ?? [];
      for (final itemData in importedItems) {
        try {
          final file = itemData['file'] as String?;
          final text = itemData['text'] as String? ??
              itemData['content'] as String? ??
              '';

          // Image items (file only, no text): skip with a note since we can't
          // re-import binary data without the original PocketBase file storage.
          if (file != null && text.isEmpty) {
            skipped++;
            errors.add('Skipped image item (no text): $file');
            continue;
          }

          if (text.isEmpty) {
            skipped++;
            continue;
          }

          final tagIdsRaw = itemData['tag_ids'] as List<dynamic>?;
          final tagIds = tagIdsRaw?.map((e) => e.toString()).toList();

          final created = await _pocketBaseService.createClipboardItem(text, tagIds: tagIds);

          // Restore metadata if present in export
          final updateData = <String, dynamic>{};
          if (itemData['json'] != null) {
            updateData['json'] = itemData['json'];
          }
          if (itemData['ai'] != null &&
              itemData['ai'] is Map &&
              (itemData['ai'] as Map).isNotEmpty) {
            updateData['ai'] = itemData['ai'];
          }
          if (itemData['copied_at'] != null &&
              itemData['copied_at'] is List &&
              (itemData['copied_at'] as List).isNotEmpty) {
            updateData['copied_at'] = itemData['copied_at'];
          }

          if (updateData.isNotEmpty) {
            try {
              await _pocketBaseService.updateClipboardItem(created.id, updateData);
            } catch (updateErr) {
              debugPrint('Warning: item created but metadata update failed: $updateErr');
            }
          }

          imported++;
        } catch (e) {
          errors.add('Item import error: $e');
          skipped++;
        }
      }

      // Import todos. Tasks are self-contained snapshots, so they restore even
      // when the clip they came from is not in the file (or was pruned).
      final importedTodos = data['todos'] as List<dynamic>? ?? [];
      for (final todoData in importedTodos) {
        try {
          if (todoData is! Map) {
            skipped++;
            continue;
          }
          final todo = TodoItem.fromExportJson(
            Map<String, dynamic>.from(todoData),
          );
          if (todo == null) {
            skipped++;
            continue;
          }
          await _pocketBaseService.createTodo(
            title: todo.title,
            content: todo.content,
            status: todo.status,
            dueAt: todo.dueAt,
            priority: todo.priority,
            sortOrder: todo.sortOrder,
          );
          todosImported++;
        } catch (e) {
          errors.add('Todo import error: $e');
          skipped++;
        }
      }

      debugPrint('✅ Imported $imported items, $todosImported todos, skipped $skipped');
      return ImportResult(
        imported: imported,
        skipped: skipped,
        errors: errors,
        todosImported: todosImported,
      );
    } catch (e) {
      debugPrint('❌ Import failed: $e');
      return ImportResult(imported: 0, skipped: 0, errors: [e.toString()]);
    }
  }

  String _pad(int n) => n.toString().padLeft(2, '0');
}
