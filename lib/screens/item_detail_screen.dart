import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../providers/clipboard_provider.dart';
import '../providers/snippet_provider.dart';
import '../providers/todo_provider.dart';
import '../models/clipboard_item.dart';
import '../models/todo_item.dart';
import '../widgets/ai_results_section.dart';
import '../widgets/copied_at_timeline.dart';
import '../widgets/json_viewer.dart';
import '../widgets/file_attachment_section.dart';
import '../widgets/smart_content_preview.dart';
import '../widgets/ocr_section.dart';
import '../utils/theme.dart';
import '../widgets/content_action_bar.dart';

class ItemDetailScreen extends StatefulWidget {
  final ClipboardItem item;
  final bool startInEditMode;

  const ItemDetailScreen({
    super.key,
    required this.item,
    this.startInEditMode = false,
  });

  @override
  State<ItemDetailScreen> createState() => _ItemDetailScreenState();
}

class _ItemDetailScreenState extends State<ItemDetailScreen> {
  late TextEditingController _contentController;
  late ClipboardItem _currentItem;
  bool _isEditing = false;

  /// Snippets are reusable text. Image clips have no text body to store, so the
  /// action is disabled instead of silently saving an empty snippet.
  bool get _canSaveAsSnippet =>
      _currentItem.file == null ||
      _currentItem.file!.isEmpty ||
      _currentItem.displayContent.trim().isNotEmpty;

  /// Tasks need something to store: a text clip, or an image clip with OCR
  /// text. Otherwise the task would be an untitled empty row.
  bool get _canAddToTodo => _currentItem.displayContent.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _currentItem = widget.item;
    _isEditing = widget.startInEditMode;
    _contentController =
        TextEditingController(text: widget.item.displayContent);
  }

  @override
  void dispose() {
    _contentController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ClipboardProvider>();
    final dateFormat = DateFormat('MMM dd, yyyy HH:mm');
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? AppTheme.baseDark : AppTheme.surfaceLight,
      appBar: AppBar(
        title: const Text('Clipboard Item', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
        actions: [
          if (_isEditing)
            IconButton(
              icon: const Icon(Icons.check, size: 18),
              onPressed: () => _saveChanges(provider),
            )
          else
            IconButton(
              icon: const Icon(Icons.edit_outlined, size: 18),
              onPressed: () => setState(() => _isEditing = true),
            ),
          IconButton(
            icon: const Icon(Icons.copy_outlined, size: 18),
            onPressed: () => _copyToClipboard(provider),
          ),
          IconButton(
            icon: const Icon(Icons.bookmark_add_outlined, size: 18),
            tooltip: _canSaveAsSnippet
                ? 'Save as Snippet: keep a permanent, reusable text copy in '
                    'the Snippets library (this does not tag the clip)'
                : 'Snippets store text only. Images stay in clipboard history.',
            onPressed: _canSaveAsSnippet ? () => _saveAsSnippet(context) : null,
          ),
          IconButton(
            icon: const Icon(Icons.checklist_rtl, size: 18),
            tooltip: _canAddToTodo
                ? 'Add to TODO: keeps a copy of this text as a task'
                : 'Nothing to add: images stay in clipboard history',
            onPressed: _canAddToTodo ? () => _addToTodo(context) : null,
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, size: 18),
            onPressed: () => _deleteItem(provider),
            color: AppTheme.coralColor,
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Image/Screenshot Section - Show at top if it's an image
            if (_currentItem.file != null && _currentItem.file!.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: FileAttachmentSection(
                  file: _currentItem.file,
                  itemId: _currentItem.id,
                ),
              ),
              // OCR text extraction for images
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: OcrSection(
                  fileUrl: _currentItem.file!,
                  itemId: _currentItem.id,
                ),
              ),
            ],

            // Content Section - Show JSON viewer if JSON exists, otherwise show text content
            if (_currentItem.json != null &&
                _currentItem.json is Map &&
                (_currentItem.json as Map).isNotEmpty)
              // JSON Content - Show as JSON viewer
              JsonViewer(jsonData: _currentItem.json)
            else if (_currentItem.displayContent.isNotEmpty)
              // Regular Text Content
              Container(
                decoration: isDark
                    ? AppTheme.glassyDark(context)
                    : AppTheme.glassyLight(context),
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.content_paste_rounded,
                            size: 18, color: AppTheme.primaryColor),
                        SizedBox(width: 8),
                        Text(
                          'Content',
                          style: TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (_isEditing)
                      TextField(
                        controller: _contentController,
                        maxLines: null,
                        decoration: const InputDecoration(
                          border: OutlineInputBorder(),
                          labelText: 'Content',
                        ),
                        autofocus: true,
                      )
                    else
                      SmartContentPreview(
                        content: _currentItem.displayContent,
                        isDark: isDark,
                        isGridView: false,
                      ),
                  ],
                ),
              ),

            // Content-type-aware actions (URL → open browser, JSON → format, etc.)
            if (!_isEditing && _currentItem.displayContent.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: ContentActionBar(
                  content: _currentItem.displayContent,
                  isDark: isDark,
                ),
              ),

            const SizedBox(height: 16),

            // Unified AI Analysis Section (dynamic - shows all AI fields)
            if (_currentItem.hasAiAnalysis)
              Container(
                decoration: isDark
                    ? AppTheme.glassyDark(context)
                    : AppTheme.glassyLight(context),
                padding: const EdgeInsets.all(16),
                child: AiResultsSection(ai: _currentItem.ai),
              ),

            const SizedBox(height: 12),

            // Metadata Section
            _MetadataSection(
              createdAt: _currentItem.createdAt,
              updatedAt: _currentItem.updatedAt,
              copiedAt: _currentItem.copiedAt,
              dateFormat: dateFormat,
            ),

            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  void _saveChanges(ClipboardProvider provider) async {
    // 1. Create updated item
    final updated = _currentItem.copyWith(text: _contentController.text);

    // 2. Optimistic local update
    setState(() {
      _currentItem = updated;
      _isEditing = false;
    });

    // 3. Call provider to update
    // Provider already handles optimistic update for the list
    await provider.updateItem(updated);
  }

  void _copyToClipboard(ClipboardProvider provider) async {
    await provider.copyItem(_currentItem);
    if (mounted) {
      final updated = provider.items.firstWhere(
        (i) => i.id == _currentItem.id,
        orElse: () => _currentItem,
      );
      setState(() {
        _currentItem = updated;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Copied to clipboard')),
      );
    }
  }

  void _deleteItem(ClipboardProvider provider) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Item'),
        content: const Text('Are you sure you want to delete this item?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await provider.deleteItem(_currentItem.id);
      if (mounted) {
        Navigator.pop(context);
      }
    }
  }

  void _saveAsSnippet(BuildContext context) {
    final content = _currentItem.displayContent;
    if (content.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cannot save empty content as snippet')),
      );
      return;
    }
    final title = content.length > 40 ? content.substring(0, 40) : content;
    context.read<SnippetProvider>().addSnippet(
          title: title,
          content: content,
        );
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Saved as snippet'),
        duration: Duration(seconds: 1),
      ),
    );
  }

  void _addToTodo(BuildContext context) {
    final todos = context.read<TodoProvider?>();
    if (todos == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('TODO list unavailable in this window')),
      );
      return;
    }
    final content = _currentItem.displayContent;
    final title = TodoItem.titleFromContent(content);
    todos.addTodo(title: title, content: content, clipId: _currentItem.id);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Added to TODO: $title'),
        duration: const Duration(seconds: 2),
      ),
    );
  }
}

class _MetadataSection extends StatelessWidget {
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<String> copiedAt;
  final DateFormat dateFormat;

  const _MetadataSection({
    required this.createdAt,
    required this.updatedAt,
    required this.copiedAt,
    required this.dateFormat,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      decoration:
          isDark ? AppTheme.glassyDark(context) : AppTheme.glassyLight(context),
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(
                Icons.info_outline,
                size: 20,
                color: AppTheme.textPrimary,
              ),
              SizedBox(width: 8),
              Text(
                'Metadata',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(
                Icons.access_time,
                size: 16,
                color: AppTheme.textSecondary,
              ),
              const SizedBox(width: 8),
              Text(
                'Created: ${dateFormat.format(createdAt)}',
                style: const TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 13,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(
                Icons.update,
                size: 16,
                color: AppTheme.textSecondary,
              ),
              const SizedBox(width: 8),
              Text(
                'Updated: ${dateFormat.format(updatedAt)}',
                style: const TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 13,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          CopiedAtTimeline(copiedAt: copiedAt),
        ],
      ),
    );
  }
}
