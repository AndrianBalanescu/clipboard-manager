import 'package:flutter/material.dart';
import '../utils/theme.dart';
import 'package:provider/provider.dart';
import '../providers/clipboard_provider.dart';
import '../models/tag.dart';
import '../widgets/tag_creation_dialog.dart';

class TagsScreen extends StatefulWidget {
  const TagsScreen({super.key});

  @override
  State<TagsScreen> createState() => _TagsScreenState();
}

class _TagsScreenState extends State<TagsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<ClipboardProvider>().loadTags();
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: isDark ? AppTheme.baseDark : AppTheme.surfaceLight,
      appBar: AppBar(
        title: const Text('Tags', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
        actions: [
          IconButton(
            icon: const Icon(Icons.add, size: 18),
            tooltip: 'New Tag',
            onPressed: () => showCreateTagDialog(context),
          ),
        ],
      ),
      body: Consumer<ClipboardProvider>(
        builder: (context, provider, child) {
          if (provider.tags.isEmpty) {
            return const Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.label_outline,
                      size: 48, color: AppTheme.iconMutedDark),
                  SizedBox(height: 12),
                  Text(
                    'No tags yet',
                    style:
                        TextStyle(color: AppTheme.textSecondary, fontSize: 15),
                  ),
                ],
              ),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: provider.tags.length,
            itemBuilder: (context, index) {
              final tag = provider.tags[index];
              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  dense: true,
                  leading: CircleAvatar(
                    radius: 14,
                    backgroundColor:
                        Color(int.parse(tag.color.replaceFirst('#', '0xFF'))),
                    child: const Icon(Icons.label,
                        color: AppTheme.cardLight, size: 15),
                  ),
                  title: Text(tag.name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline,
                        color: AppTheme.coralColor, size: 18),
                    onPressed: () => _deleteTag(context, provider, tag),
                  ),
                ),
              );
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton.small(
        backgroundColor: AppTheme.primaryColor,
        foregroundColor: AppTheme.textBright,
        onPressed: () => showCreateTagDialog(context),
        child: const Icon(Icons.add, size: 18),
      ),
    );
  }

  void _deleteTag(BuildContext context, ClipboardProvider provider, Tag tag) {
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete Tag'),
        content: Text('Are you sure you want to delete "${tag.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              provider.deleteTag(tag.id);
              Navigator.pop(dialogContext);
            },
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }
}
