import 'package:flutter/material.dart';
import '../utils/theme.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/snippet_provider.dart';
import '../models/snippet.dart';

class SnippetsScreen extends StatefulWidget {
  const SnippetsScreen({super.key});

  @override
  State<SnippetsScreen> createState() => _SnippetsScreenState();
}

class _SnippetsScreenState extends State<SnippetsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<SnippetProvider>().loadSnippets();
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: isDark ? AppTheme.baseDark : AppTheme.surfaceLight,
      appBar: AppBar(
        title: const Text('Snippets', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
        actions: [
          IconButton(
            icon: const Icon(Icons.add, size: 18),
            onPressed: () => _showEditDialog(context),
          ),
        ],
      ),
      body: Consumer<SnippetProvider>(
        builder: (context, provider, _) {
          if (provider.isLoading && provider.snippets.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }
          if (provider.snippets.isEmpty) {
            return _buildEmptyState(context);
          }
          return Column(
            children: [
              if (provider.categories.isNotEmpty)
                _buildCategoryChips(provider),
              Expanded(child: _buildList(context, provider)),
            ],
          );
        },
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.bookmark_outline, size: 64, color: AppTheme.iconMutedDark),
          const SizedBox(height: 16),
          const Text('No snippets yet',
              style: TextStyle(color: AppTheme.textSecondary, fontSize: 16)),
          const SizedBox(height: 8),
          FilledButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('Create Snippet'),
            onPressed: () => _showEditDialog(context),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryChips(SnippetProvider provider) {
    final cats = provider.categories;
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: [
          _chip('All', null, provider),
          ...cats.map((c) => _chip(c, c, provider)),
        ],
      ),
    );
  }

  Widget _chip(String label, String? value, SnippetProvider provider) {
    final selected = provider.filterCategory == value;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: FilterChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => provider.setCategoryFilter(selected ? null : value),
      ),
    );
  }

  Widget _buildList(BuildContext context, SnippetProvider provider) {
    return ListView.builder(
      padding: const EdgeInsets.all(8),
      itemCount: provider.snippets.length,
      itemBuilder: (context, index) {
        final snippet = provider.snippets[index];
        return Card(
          child: ListTile(
            title: Text(
              snippet.title,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (snippet.shortcut != null && snippet.shortcut!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      '/${snippet.shortcut}',
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.primary,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                Text(
                  snippet.content,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
            trailing: PopupMenuButton<String>(
              onSelected: (action) {
                if (action == 'copy') _copySnippet(context, snippet);
                if (action == 'edit') _showEditDialog(context, snippet: snippet);
                if (action == 'delete') _confirmDelete(context, snippet);
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'copy', child: Text('Copy')),
                const PopupMenuItem(value: 'edit', child: Text('Edit')),
                const PopupMenuItem(
                    value: 'delete',
                    child: Text('Delete',
                        style: TextStyle(color: Colors.red))),
              ],
            ),
            onTap: () => _copySnippet(context, snippet),
          ),
        );
      },
    );
  }

  void _copySnippet(BuildContext context, Snippet snippet) {
    Clipboard.setData(ClipboardData(text: snippet.content));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Copied: ${snippet.title}'),
        duration: const Duration(seconds: 1),
      ),
    );
  }

  void _showEditDialog(BuildContext context, {Snippet? snippet}) {
    showDialog(
      context: context,
      builder: (_) => _SnippetEditDialog(snippet: snippet),
    );
  }

  void _confirmDelete(BuildContext context, Snippet snippet) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete snippet?'),
        content: Text('"${snippet.title}" will be permanently deleted.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            onPressed: () {
              context.read<SnippetProvider>().deleteSnippet(snippet.id);
              Navigator.pop(context);
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }
}

class _SnippetEditDialog extends StatefulWidget {
  final Snippet? snippet;

  const _SnippetEditDialog({this.snippet});

  @override
  State<_SnippetEditDialog> createState() => _SnippetEditDialogState();
}

class _SnippetEditDialogState extends State<_SnippetEditDialog> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _contentCtrl;
  late final TextEditingController _categoryCtrl;
  late final TextEditingController _shortcutCtrl;
  final _formKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.snippet?.title ?? '');
    _contentCtrl = TextEditingController(text: widget.snippet?.content ?? '');
    _categoryCtrl =
        TextEditingController(text: widget.snippet?.category ?? 'General');
    _shortcutCtrl =
        TextEditingController(text: widget.snippet?.shortcut ?? '');
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    _categoryCtrl.dispose();
    _shortcutCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.snippet != null;
    return AlertDialog(
      title: Text(isEdit ? 'Edit Snippet' : 'New Snippet'),
      content: SizedBox(
        width: 400,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: _titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Title',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) =>
                      v == null || v.trim().isEmpty ? 'Required' : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _contentCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Content',
                    border: OutlineInputBorder(),
                  ),
                  maxLines: 6,
                  validator: (v) =>
                      v == null || v.trim().isEmpty ? 'Required' : null,
                ),
                const SizedBox(height: 12),
 TextFormField(
                  controller: _categoryCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Category',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
 TextFormField(
                  controller: _shortcutCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Shortcut (optional)',
                    hintText: 'e.g. sig, addr',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _save,
          child: Text(isEdit ? 'Update' : 'Create'),
        ),
      ],
    );
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    final provider = context.read<SnippetProvider>();
    final shortcut = _shortcutCtrl.text.trim();

    if (widget.snippet == null) {
      provider.addSnippet(
        title: _titleCtrl.text.trim(),
        content: _contentCtrl.text,
        category: _categoryCtrl.text.trim().isEmpty
            ? 'General'
            : _categoryCtrl.text.trim(),
        shortcut: shortcut.isEmpty ? null : shortcut,
      );
    } else {
      provider.updateSnippet(widget.snippet!.copyWith(
        title: _titleCtrl.text.trim(),
        content: _contentCtrl.text,
        category: _categoryCtrl.text.trim().isEmpty
            ? 'General'
            : _categoryCtrl.text.trim(),
        shortcut: shortcut.isEmpty ? null : shortcut,
      ));
    }
    Navigator.pop(context);
  }
}