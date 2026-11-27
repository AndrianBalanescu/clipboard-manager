import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../utils/theme.dart';
import '../providers/clipboard_provider.dart';

/// Dynamic AI Results Section
/// Renders all key/value pairs from the 'ai' field dynamically
/// No hardcoded field names - displays whatever the AI returns
class AiResultsSection extends StatelessWidget {
  final Map<String, dynamic> ai;
  final bool compact; // For card view vs detail view

  const AiResultsSection({
    super.key,
    required this.ai,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    if (ai.isEmpty) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (compact) {
      return _buildCompactView(context, isDark);
    }

    return _buildFullView(context, isDark);
  }

  /// Compact view for clipboard cards - shows key highlights
  Widget _buildCompactView(BuildContext context, bool isDark) {
    final widgets = <Widget>[];

    // Tags (if present)
    final tags = _getTags();
    if (tags.isNotEmpty) {
      widgets.add(_buildTagsRow(tags, isDark, compact: true));
    }

    // Summary (if present)
    final summary = ai['summary']?.toString();
    if (summary != null && summary.isNotEmpty) {
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            summary,
            style: const TextStyle(
              fontSize: 11,
              fontStyle: FontStyle.italic,
              color: AppTheme.textSecondary,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
    }

    if (widgets.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: widgets,
    );
  }

  /// Full view for detail screen - shows all fields
  Widget _buildFullView(BuildContext context, bool isDark) {
    final sections = <Widget>[];

    // Group fields by type for better organization
    final tags = _getTags();
    final summary = ai['summary']?.toString();

    // Tags section
    if (tags.isNotEmpty) {
      sections.add(_buildSection(
        context,
        isDark,
        icon: Icons.tag,
        title: 'Tags',
        child: _buildTagsRow(tags, isDark),
        copyValue: tags.join(', '),
      ));
    }

    // Summary section
    if (summary != null && summary.isNotEmpty) {
      sections.add(_buildSection(
        context,
        isDark,
        icon: Icons.summarize,
        title: 'Summary',
        child: Text(
          summary,
          style: const TextStyle(
            fontSize: 14,
            color: AppTheme.textPrimary,
          ),
        ),
        copyValue: summary,
      ));
    }

    // Any other custom fields not handled above
    final handledKeys = {
      'tags',
      'summary',
    };

    for (final entry in ai.entries) {
      if (!handledKeys.contains(entry.key) && entry.value != null) {
        sections.add(_buildSection(
          context,
          isDark,
          icon: Icons.auto_awesome,
          title: _formatKeyName(entry.key),
          child: _buildDynamicValue(entry.value, isDark),
          copyValue: entry.value is List
              ? entry.value.join(', ')
              : entry.value.toString(),
        ));
      }
    }

    if (sections.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Header
        const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: Row(
            children: [
              Icon(
                Icons.psychology,
                size: 20,
                color: AppTheme.accentColor,
              ),
              SizedBox(width: 8),
              Text(
                'AI Analysis',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.textPrimary,
                ),
              ),
            ],
          ),
        ),
        ...sections,
      ],
    );
  }

  Widget _buildSection(
    BuildContext context,
    bool isDark, {
    required IconData icon,
    Color? iconColor,
    required String title,
    required Widget child,
    String? copyValue,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.surfaceDark : AppTheme.cardLight,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: iconColor ?? AppTheme.accentColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              if (copyValue != null && copyValue.isNotEmpty)
                IconButton(
                  icon: const Icon(
                    Icons.content_copy,
                    size: 16,
                    color: AppTheme.textSecondary,
                  ),
                  onPressed: () async {
                    final clipboardProvider = context.read<ClipboardProvider>();
                    await clipboardProvider.clipboardService
                        .copyToClipboard(copyValue);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('$title copied to clipboard'),
                          duration: const Duration(seconds: 2),
                        ),
                      );
                    }
                  },
                  tooltip: 'Copy $title',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
            ],
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }

  Widget _buildTagsRow(List<String> tags, bool isDark, {bool compact = false}) {
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: tags
          .map((tag) => Container(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 6 : 8,
                  vertical: compact ? 2 : 4,
                ),
                decoration: BoxDecoration(
                  color: AppTheme.primaryColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  tag,
                  style: TextStyle(
                    fontSize: compact ? 10 : 12,
                    color: AppTheme.primaryColor,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ))
          .toList(),
    );
  }

  Widget _buildDynamicValue(dynamic value, bool isDark) {
    if (value is List) {
      return Wrap(
        spacing: 6,
        runSpacing: 4,
        children: value
            .map((v) => Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTheme.iconMutedDark.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    v.toString(),
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ))
            .toList(),
      );
    }

    if (value is Map) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: value.entries
            .map((e) => Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${_formatKeyName(e.key.toString())}: ',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          e.value.toString(),
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ))
            .toList(),
      );
    }

    return Text(
      value.toString(),
      style: const TextStyle(
        fontSize: 14,
        color: AppTheme.textPrimary,
      ),
    );
  }

  List<String> _getTags() {
    final tags = ai['tags'];
    if (tags is List) return tags.map((e) => e.toString()).toList();
    return [];
  }

  String _formatKeyName(String key) {
    // Convert snake_case to Title Case
    return key
        .split('_')
        .map((word) =>
            word.isEmpty ? '' : '${word[0].toUpperCase()}${word.substring(1)}')
        .join(' ');
  }
}
