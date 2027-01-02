import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/clipboard_item.dart';
import '../models/todo_item.dart';
import '../providers/clipboard_provider.dart';
import '../providers/snippet_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/view_provider.dart';
import '../utils/theme.dart';
import 'tag_creation_dialog.dart';
import 'smart_content_preview.dart';
import 'code_transform_dialog.dart';
import '../providers/todo_provider.dart';
import '../services/code_transform_service.dart';
import '../services/quick_action_service.dart';
import '../services/secret_redaction_service.dart';

// PocketBase file URL builder
const String _pocketBaseUrl = 'http://127.0.0.1:8099';
const String _clipboardCollectionId = 'clipboard';

class ClipboardItemCard extends StatelessWidget {
  final ClipboardItem item;
  final VoidCallback onCopy; // Click on card copies
  final VoidCallback onDetail; // Single click opens detail view
  final VoidCallback onEdit; // Double click / edit button opens edit view
  final VoidCallback onDelete;
  final String? dragData; // Item ID for dragging
  final bool isGridView; // Whether card is in grid view (affects margin)

  const ClipboardItemCard({
    super.key,
    required this.item,
    required this.onCopy,
    required this.onDetail,
    required this.onEdit,
    required this.onDelete,
    this.dragData,
    this.isGridView = false,
  });

  // Get prompts that should be displayed in main view
  List<MapEntry<String, dynamic>> _getMainDisplayPrompts(
    SettingsProvider settings,
  ) {
    final prompts = <MapEntry<String, dynamic>>[];

    for (final promptEntry in settings.prompts.entries) {
      final promptConfig = promptEntry.value;
      if (promptConfig.enabled && promptConfig.mainDisplay) {
        final aiValue = item.ai[promptEntry.key];
        if (aiValue != null) {
          prompts.add(MapEntry(promptEntry.key, aiValue));
        }
      }
    }

    return prompts;
  }

  /// Check if this item has an image file
  bool get hasImage => item.file != null && item.file!.isNotEmpty;

  // Helper function to format key names
  String _formatKeyName(String key) {
    // Convert snake_case to Title Case
    return key
        .split('_')
        .map(
          (word) => word.isEmpty
              ? ''
              : '${word[0].toUpperCase()}${word.substring(1)}',
        )
        .join(' ');
  }

  // Build tooltip text with all AI prompts
  String _buildCardTooltip() {
    final parts = <String>[];

    // Add summary if available
    final summary = item.summary;
    if (summary != null && summary.isNotEmpty) {
      parts.add('Summary: $summary');
    }

    // Add action if available
    final action = item.action;
    if (action != null && action.isNotEmpty) {
      parts.add('Action: $action');
    }

    // Add all other AI prompts
    for (final entry in item.ai.entries) {
      if (entry.key != 'summary' &&
          entry.key != 'action' &&
          entry.value != null) {
        final value = entry.value is List
            ? entry.value.join(', ')
            : entry.value.toString();
        parts.add('${_formatKeyName(entry.key)}: $value');
      }
    }

    return parts.isEmpty ? 'No AI analysis available' : parts.join('\n\n');
  }

  /// Build the PocketBase file URL for the image
  String? get imageUrl {
    if (!hasImage) return null;
    // PocketBase file URL format: /api/files/{collectionId}/{recordId}/{filename}
    return '$_pocketBaseUrl/api/files/$_clipboardCollectionId/${item.id}/${item.file}';
  }

  // Use new model getters for AI data
  List<String> _getAiTags() => item.aiTags;
  String? _getRating() => item.rating;
  String? _getQualityScore() => item.qualityScore?.toString();
  String? _getMainIdea() => item.mainIdea;

  // Get rating color
  Color _getRatingColor(String? rating) {
    if (rating == null) return AppTheme.iconMutedDark;
    final r = rating.toLowerCase();
    if (r.contains('s tier')) return AppTheme.accentColor;
    if (r.contains('a tier')) return AppTheme.emeraldColor;
    if (r.contains('b tier')) return AppTheme.primaryColor;
    if (r.contains('c tier')) return AppTheme.amberColor;
    if (r.contains('d tier')) return AppTheme.coralColor;
    return AppTheme.iconMutedDark;
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final clipboardProvider = context.watch<ClipboardProvider>();
    final isSelectionMode = clipboardProvider.selectionMode;
    final isSelected = isSelectionMode && clipboardProvider.isSelected(item.id);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dateFormat = DateFormat('MMM dd HH:mm');
    final content = item.displayContent;
    // ViewProvider is available in the app (main & settings engines); fall
    // back to the default 100px preview when the card is hosted standalone
    // (e.g. isolated widget tests).
    final ViewProvider? view = context.watch<ViewProvider?>();
    final cardHeight = view?.cardHeight ?? 100;
    final previewHeight = cardHeight.toDouble();
    final listMaxHeight = cardHeight * 3.0;

    final aiTags = _getAiTags();
    final rating = _getRating();
    final qualityScore = _getQualityScore();
    final mainIdea = _getMainIdea();
    final mainDisplayPrompts = _getMainDisplayPrompts(settings);
    final action = item.action;

    final inkWell = InkWell(
      // In selection mode, tapping toggles selection instead of copying.
      onTap: isSelectionMode
          ? () => clipboardProvider.toggleItemSelection(item.id)
          : onCopy,
      onDoubleTap: isSelectionMode ? null : onDetail,
      borderRadius: BorderRadius.circular(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Content preview - Edge-to-edge full width and top.
          // The big AI tooltip is attached ONLY to this preview zone: hovering
          // the toolbar buttons, tags or the copied badge must NOT pop it.
          _ConstrainedTooltip(
            message: _buildCardTooltip(),
            maxWidth: 300,
            waitDuration: const Duration(milliseconds: 1500),
            preferBelow: true,
            child: isGridView
              ? (hasImage && imageUrl != null
                  ? SizedBox(
                      height: previewHeight,
                      child: _ImagePreview(
                        imageUrl: imageUrl!,
                        isDark: isDark,
                        isGridView: true,
                      ),
                    )
                  : SizedBox(
                      height: previewHeight,
                      child: ClipRect(
                        child: SmartContentPreview(
                          content: content,
                          isDark: isDark,
                          isGridView: true,
                          maxLines: null,
                          item: item,
                        ),
                      ),
                    ))
              : (hasImage && imageUrl != null
                  ? _ImagePreview(imageUrl: imageUrl!, isDark: isDark)
                  : Container(
                      constraints: BoxConstraints(
                        minHeight: 40,
                        maxHeight: listMaxHeight,
                      ),
                      child: ClipRect(
                        child: SmartContentPreview(
                          content: content,
                          isDark: isDark,
                          isGridView: false,
                          maxLines: 6,
                          item: item,
                        ),
                      ),
                    )),
          ),

          // Optional metadata section
          if (aiTags.isNotEmpty ||
              rating != null ||
              qualityScore != null ||
              mainIdea != null ||
              action != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: SizedBox(
                height: isGridView ? 18 : 22,
                child: _MetadataRow(
                  aiTags: aiTags,
                  rating: rating,
                  qualityScore: qualityScore,
                  copiedAt: item.copiedAt,
                  copyCount: item.copiedAt.length,
                  ratingColor: _getRatingColor(rating),
                  isDark: isDark,
                  onTagTap: (tag) => clipboardProvider
                      .setFilterAiTag(clipboardProvider.filterAiTag == tag ? null : tag),
                  activeAiTag: clipboardProvider.filterAiTag,
                ),
              ),
            ),

          // Optional prompts displayed in main view
          if (mainDisplayPrompts.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: mainDisplayPrompts
                    .map(
                      (prompt) => Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: _PromptChip(
                          promptName: prompt.key,
                          value: prompt.value,
                          isDark: isDark,
                        ),
                      ),
                    )
                    .toList(),
              ),
            ),

          // Standardized bottom toolbar - Exactly at bottom, 1px padding
          _BottomToolbar(
            item: item,
            dragData: dragData,
            onEdit: onEdit,
            onDelete: onDelete,
            dateFormat: dateFormat,
            updatedAt: item.updatedAt,
            isGridView: isGridView,
          ),
        ],
      ),
    );

    // The card-level tooltip lives on the content preview only (see above),
    // so action buttons, tags and badges never trigger it.
    final cardBody = inkWell;

    final draggableCard = (dragData == null || isSelectionMode)
        ? cardBody
        : LongPressDraggable<String>(
            data: dragData!,
            feedback: Material(
              color: Colors.transparent,
              elevation: 6,
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: 320,
                height: 240,
                child: Opacity(opacity: 0.9, child: cardBody),
              ),
            ),
            childWhenDragging: Opacity(
              opacity: 0.35,
              child: SizedBox(width: 320, height: 240, child: cardBody),
            ),
            dragAnchorStrategy: pointerDragAnchorStrategy,
            child: cardBody,
          );

    return Container(
      margin: isGridView ? EdgeInsets.zero : const EdgeInsets.only(bottom: 4),
      // In grid view, cards auto-size based on content (especially prompts)
      // In list view, use minHeight to ensure cards are readable
      constraints: isGridView
          ? const BoxConstraints(
              minHeight: 100, // Minimum height for grid cards
            )
          : const BoxConstraints(
              minHeight: 140, // Min height for list view
            ),
      clipBehavior: Clip.antiAlias,
      decoration: isSelected
          ? BoxDecoration(
              color: isDark
                  ? AppTheme.primaryColor.withValues(alpha: 0.14)
                  : AppTheme.primaryColor.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: AppTheme.primaryColor,
                width: 1.5,
              ),
            )
          : (isDark
              ? AppTheme.glassyDark(context, radius: 10)
              : AppTheme.glassyLight(context, radius: 10)),
      child: Material(
        clipBehavior: Clip.none,
        color: Colors.transparent,
        child: isSelectionMode
            ? Stack(
                children: [
                  draggableCard,
                  Positioned(
                    top: 6,
                    right: 6,
                    child: IgnorePointer(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: isSelected
                              ? AppTheme.primaryColor
                              : (isDark
                                  ? AppTheme.surfaceDark
                                  : AppTheme.cardLight),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isSelected
                                ? AppTheme.primaryColor
                                : (isDark
                                    ? AppTheme.borderDark
                                    : AppTheme.borderLight),
                            width: 1.5,
                          ),
                        ),
                        child: isSelected
                            ? const Icon(Icons.check,
                                size: 13, color: AppTheme.textBright)
                            : null,
                      ),
                    ),
                  ),
                ],
              )
            : draggableCard,
      ),
    );
  }
}

// Metadata row widget - handles optional AI data
class _MetadataRow extends StatelessWidget {
  final List<String> aiTags;
  final String? rating;
  final String? qualityScore;
  final int copyCount;
  final List<String> copiedAt;
  final Color ratingColor;
  final bool isDark;
  final ValueChanged<String>? onTagTap;
  final String? activeAiTag;

  const _MetadataRow({
    required this.aiTags,
    this.rating,
    this.qualityScore,
    required this.copyCount,
    required this.copiedAt,
    required this.ratingColor,
    required this.isDark,
    this.onTagTap,
    this.activeAiTag,
  });

  String _buildCopiedAtTooltip() {
    if (copiedAt.isEmpty) return 'No copy history yet';

    final parsed = <DateTime>[];
    final rawFallbacks = <String>[];

    for (final value in copiedAt) {
      final parsedDate = DateTime.tryParse(value);
      if (parsedDate != null) {
        parsed.add(parsedDate.toLocal());
      } else {
        rawFallbacks.add(value);
      }
    }

    parsed.sort((a, b) => b.compareTo(a));
    final dateFormat = DateFormat('MMM dd, yyyy HH:mm:ss');
    final formatted = parsed.map(dateFormat.format);

    return [
      ...formatted,
      ...rawFallbacks, // Keep any unparseable strings visible
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // AI Tags with tooltip
          if (aiTags.isNotEmpty)
            _ConstrainedTooltip(
              message: activeAiTag != null
                  ? 'Tag filter active: $activeAiTag (tap a chip to clear)'
                  : 'Filter by tag:\n${aiTags.join(', ')}',
              maxWidth: 200,
              waitDuration: const Duration(milliseconds: 500),
              preferBelow: false,
              child: Row(
                children: [
                  ...aiTags.take(3).map((tag) {
                    final selected = activeAiTag == tag;
                    return Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: GestureDetector(
                        onTap: onTagTap == null ? null : () => onTagTap!(tag),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.primaryColor.withValues(
                              alpha: selected ? 0.4 : 0.15,
                            ),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: AppTheme.primaryColor.withValues(
                                alpha: selected ? 1.0 : 0.3,
                              ),
                              width: selected ? 1 : 0.5,
                            ),
                          ),
                          child: Text(
                            tag.length > 12
                                ? '${tag.substring(0, 12)}...'
                                : tag,
                            style: const TextStyle(
                              fontSize: 9,
                              color: AppTheme.primaryColor,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                  if (aiTags.length > 3)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Text(
                        '+${aiTags.length - 3}',
                        style: const TextStyle(
                          fontSize: 9,
                          color: AppTheme.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                ],
              ),
            ),

          // Spacer replacement to keep badges separated without flex
          if (aiTags.isNotEmpty) const SizedBox(width: 8),

          // Copy history badge
          if (copiedAt.isNotEmpty)
            _ConstrainedTooltip(
              message: _buildCopiedAtTooltip(),
              maxWidth: 260,
              waitDuration: const Duration(milliseconds: 350),
              preferBelow: true,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: isDark ? 0.13 : 0.10),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: Colors.green.withValues(alpha: 0.3),
                    width: 0.5,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.content_copy,
                      size: 9,
                      // Dimmed: full-saturation green was visually loud.
                      color: Colors.green.shade600.withValues(alpha: 0.65),
                    ),
                    const SizedBox(width: 2),
                    Text(
                      '$copyCount',
                      style: TextStyle(
                        fontSize: 9,
                        color: Colors.green.shade600.withValues(alpha: 0.65),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// Standardized bottom toolbar - Always present with all buttons
class _BottomToolbar extends StatelessWidget {
  final ClipboardItem item;
  final String? dragData;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final DateFormat dateFormat;
  final DateTime updatedAt;
  final bool isGridView;

  const _BottomToolbar({
    required this.item,
    this.dragData,
    required this.onEdit,
    required this.onDelete,
    required this.dateFormat,
    required this.updatedAt,
    required this.isGridView,
  });

  /// Whether the Dev Tools dialog has anything real to do with this clip:
  /// JSON, cURL, a decodable JWT, an epoch timestamp, or a detectable secret.
  /// Plain prose returns false so the button stays out of the way.
  bool get _hasDevTransform {
    final text = item.text;
    if (text == null || text.isEmpty) return false;
    return CodeTransformService.instance.hasApplicableTransform(text) ||
        SecretRedactionService.instance.containsSensitiveSecrets(text);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      height: isGridView ? 24 : 26,
      padding: EdgeInsets.symmetric(horizontal: isGridView ? 6 : 8),
      decoration: BoxDecoration(
        color: isDark
            ? AppTheme.surfaceDark.withValues(alpha: 0.85)
            : AppTheme.baseLight.withValues(alpha: 0.65),
        border: Border(
          top: BorderSide(
            color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
            width: 0.8,
          ),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 180;
          final isUltraNarrow = constraints.maxWidth < 130;
          const gap = SizedBox(width: 2);

          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Drag affordance icon (single, minimal)
              if (dragData != null && !isNarrow) ...[
                _ToolbarButton(
                  icon: Icons.drag_indicator,
                  onPressed: () {}, // Drag handled by long-press on card
                  tooltip: 'Drag',
                  color: AppTheme.textFaint,
                  isGridView: isGridView,
                ),
                gap,
              ],

              // Star (Favorites)
              Consumer<ClipboardProvider>(
                builder: (context, provider, child) {
                  final isFavorited = provider.isFavorited(item);
                  return _ToolbarButton(
                    icon: isFavorited
                        ? Icons.star_rounded
                        : Icons.star_border_rounded,
                    onPressed: () => provider.toggleFavorite(item),
                    tooltip: isFavorited
                        ? 'Remove from Favorites'
                        : 'Add to Favorites',
                    color: isFavorited
                        ? AppTheme.amberColor
                        : AppTheme.textSecondary,
                    isGridView: isGridView,
                  );
                },
              ),

              // Timestamp. Flexible so a narrow card (single column side dock)
              // ellipsizes the date instead of overflowing the toolbar row.
              if (!isUltraNarrow)
                Flexible(
                  child: Padding(
                    padding:
                        EdgeInsets.symmetric(horizontal: isGridView ? 4 : 6),
                    child: Text(
                      dateFormat.format(updatedAt),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: isGridView ? 9.5 : 10.5,
                        color: AppTheme.textSecondary,
                        fontWeight: FontWeight.w500,
                        letterSpacing: -0.1,
                      ),
                    ),
                  ),
                ),

              const Spacer(),

              // Tag button
              _TagDropdownButton(item: item, isGridView: isGridView),

              // Category / workspace assignment
              if (!isNarrow) ...[
                gap,
                _GroupDropdownButton(item: item, isGridView: isGridView),
              ],

              // Developer Super-Transform (JSON, cURL, JWT, Secrets)
              //
              // Only offered when a transform actually applies. Showing it on
              // plain prose opened a dialog whose only content was "Invalid or
              // malformed JWT token" — noise on the majority of cards.
              if (!isUltraNarrow && _hasDevTransform) ...[
                gap,
                _ToolbarButton(
                  icon: Icons.auto_fix_high_rounded,
                  onPressed: () => CodeTransformDialog.show(
                    context,
                    item.displayContent,
                    title: 'Dev Transform & Mask Secrets',
                  ),
                  tooltip: 'Dev Tools: JSON/cURL/JWT/Secrets',
                  color: AppTheme.textSecondary,
                  isGridView: isGridView,
                ),
              ],

              // Quick Actions: Strip URL Tracking / Prettify / Escape
              if (!isUltraNarrow && item.text != null && item.text!.isNotEmpty) ...[
                gap,
                _QuickActionsButton(item: item, isGridView: isGridView),
              ],

              // Edit button
              if (!isUltraNarrow) ...[
                gap,
                _ToolbarButton(
                  icon: Icons.edit_outlined,
                  onPressed: onEdit,
                  tooltip: 'Edit',
                  color: AppTheme.textSecondary,
                  isGridView: isGridView,
                ),
              ],

              gap,
              // Delete button
              _ToolbarButton(
                icon: Icons.delete_outline,
                onPressed: onDelete,
                tooltip: 'Delete',
                color: AppTheme.coralColor,
                isGridView: isGridView,
              ),
            ],
          );
        },
      ),
    );
  }
}

// Toolbar button wrapper — uniform 20x20 (grid) or 22x22 (list) cell
class _ToolbarButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onPressed;
  final String tooltip;
  final Color color;
  final bool isGridView;

  const _ToolbarButton({
    required this.icon,
    required this.onPressed,
    required this.tooltip,
    required this.color,
    this.isGridView = false,
  });

  @override
  Widget build(BuildContext context) {
    final cellSize = isGridView ? 20.0 : 22.0;
    final iconSize = isGridView ? 12.5 : 13.5;

    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
            width: cellSize,
            height: cellSize,
            child: Center(
              child: Icon(icon, size: iconSize, color: color),
            ),
          ),
        ),
      ),
    );
  }
}

// Tag dropdown button
class _TagDropdownButton extends StatefulWidget {
  final ClipboardItem item;
  final bool isGridView;

  const _TagDropdownButton({required this.item, this.isGridView = false});

  @override
  State<_TagDropdownButton> createState() => _TagDropdownButtonState();
}

class _TagDropdownButtonState extends State<_TagDropdownButton> {
  bool _requestedTags = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final isGridView = widget.isGridView;
    final cellSize = isGridView ? 20.0 : 22.0;
    final iconSize = isGridView ? 12.5 : 13.5;

    return Consumer<ClipboardProvider>(
      builder: (context, provider, child) {
        // Guard the lazy tag load: scheduling it from every rebuild would
        // schedule frames forever and hang settle-based tests.
        if (provider.tags.isEmpty && !_requestedTags) {
          _requestedTags = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) provider.loadTags();
          });
        }

        final itemTags =
            provider.tags.where((tag) => item.tagIds.contains(tag.id)).toList();
        final hasTags = itemTags.isNotEmpty;

        return PopupMenuButton<String>(
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 150),
          tooltip: hasTags
              ? 'Tags: ${itemTags.map((t) => t.name).join(', ')} · '
                  'TODO / Snippet'
              : 'Add Tag, TODO or Snippet',
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          child: SizedBox(
            width: cellSize,
            height: cellSize,
            child: Center(
              child: Icon(
                hasTags ? Icons.label : Icons.label_outline,
                size: iconSize,
                color: hasTags ? AppTheme.primaryColor : AppTheme.textSecondary,
              ),
            ),
          ),
          itemBuilder: (BuildContext context) {
            return [
              if (provider.tags.isEmpty)
                const PopupMenuItem<String>(
                  enabled: false,
                  height: 34,
                  child: Text('No tags yet', style: TextStyle(fontSize: 12)),
                ),
              ...provider.tags.map((tag) {
                final isAssigned = item.tagIds.contains(tag.id);
                return PopupMenuItem<String>(
                  value: 'toggle:${tag.id}',
                  height: 34,
                  child: Row(
                    children: [
                      Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: tagColorFromHex(tag.color),
                          shape: BoxShape.circle,
                        ),
                        margin: const EdgeInsets.only(right: 8),
                      ),
                      Expanded(
                        child: Text(tag.name,
                            style: const TextStyle(fontSize: 12.5)),
                      ),
                      if (isAssigned)
                        const Icon(Icons.check,
                            size: 14, color: AppTheme.primaryColor),
                    ],
                  ),
                );
              }),
              const PopupMenuDivider(),
              const PopupMenuItem<String>(
                value: 'create',
                height: 34,
                child: Row(
                  children: [
                    Icon(Icons.add, size: 14, color: AppTheme.primaryColor),
                    SizedBox(width: 8),
                    Text('New tag...', style: TextStyle(fontSize: 12.5)),
                  ],
                ),
              ),
              const PopupMenuDivider(),
              // Quick actions live here too so a clip can be filed without
              // opening its detail screen: the tag icon is the affordance the
              // user reaches for while triaging a list of clips.
              const PopupMenuItem<String>(
                value: 'add_todo',
                height: 34,
                child: Row(
                  children: [
                    Icon(Icons.checklist_rtl, size: 14),
                    SizedBox(width: 8),
                    Text('Add to TODO', style: TextStyle(fontSize: 12.5)),
                  ],
                ),
              ),
              const PopupMenuItem<String>(
                value: 'save_snippet',
                height: 34,
                child: Row(
                  children: [
                    Icon(Icons.bookmark_add_outlined, size: 14),
                    SizedBox(width: 8),
                    Text('Save as Snippet', style: TextStyle(fontSize: 12.5)),
                  ],
                ),
              ),
            ];
          },
          onSelected: (value) async {
            if (value == 'add_todo') {
              _addToTodo(context);
              return;
            }
            if (value == 'save_snippet') {
              _saveAsSnippet(context);
              return;
            }
            if (value == 'create') {
              final created = await showCreateTagDialog(context);
              if (created == null) return;
              // Tag the card right away so creating and applying is one flow.
              final tagIds = List<String>.from(item.tagIds)..add(created.id);
              await provider.updateItem(item.copyWith(tagIds: tagIds));
              return;
            }
            if (value.startsWith('toggle:')) {
              final tagId = value.substring('toggle:'.length);
              final tagIds = List<String>.from(item.tagIds);
              if (tagIds.contains(tagId)) {
                tagIds.remove(tagId);
              } else {
                tagIds.add(tagId);
              }
              await provider.updateItem(item.copyWith(tagIds: tagIds));
            }
          },
        );
      },
    );
  }

  /// Saves the clip text as a reusable snippet. Snippets store text only, so an
  /// image clip with no OCR/text body reports why instead of saving nothing.
  void _saveAsSnippet(BuildContext context) {
    final snippets = context.read<SnippetProvider?>();
    if (snippets == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Snippets unavailable in this window'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    final content = widget.item.displayContent;
    if (content.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Snippets store text only. Images stay in history.'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    final title = content.length > 40 ? content.substring(0, 40) : content;
    snippets.addSnippet(title: title, content: content);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Saved as snippet: $title'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// Saves this clip as a TODO task with a content snapshot.
  void _addToTodo(BuildContext context) {
    final todos = context.read<TodoProvider?>();
    if (todos == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('TODO list unavailable in this window'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    final text = widget.item.displayContent;
    final title = TodoItem.titleFromContent(text);
    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Nothing to add: images stay in clipboard history'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    todos.addTodo(title: title, content: text, clipId: widget.item.id);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Added to TODO: $title'),
        duration: const Duration(seconds: 2),
      ),
    );
  }
}

/// Assigns a card to a workspace (category). "Move" here only changes the
/// workspace label; the item stays in clipboard history.
class _GroupDropdownButton extends StatelessWidget {
  final ClipboardItem item;
  final bool isGridView;

  const _GroupDropdownButton({required this.item, this.isGridView = false});

  @override
  Widget build(BuildContext context) {
    final cellSize = isGridView ? 20.0 : 22.0;
    final iconSize = isGridView ? 12.5 : 13.5;

    return Consumer<ClipboardProvider>(
      builder: (context, provider, child) {
        final current =
            provider.groups.where((group) => group.id == item.groupId).toList();
        final hasGroup = current.isNotEmpty;

        return PopupMenuButton<String>(
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 150),
          tooltip: hasGroup
              ? 'Workspace: ${current.first.name}'
              : 'Move to workspace',
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          child: SizedBox(
            width: cellSize,
            height: cellSize,
            child: Center(
              child: Icon(
                hasGroup ? Icons.folder : Icons.folder_outlined,
                size: iconSize,
                color: hasGroup ? AppTheme.emeraldColor : AppTheme.textSecondary,
              ),
            ),
          ),
          itemBuilder: (BuildContext context) {
            return [
              const PopupMenuItem<String>(
                enabled: false,
                height: 34,
                child:
                    Text('Move to workspace', style: TextStyle(fontSize: 12)),
              ),
              const PopupMenuItem<String>(
                value: '',
                height: 34,
                child: Text('Unfiled', style: TextStyle(fontSize: 12.5)),
              ),
              ...provider.groups.map(
                (group) => PopupMenuItem<String>(
                  value: group.id,
                  height: 34,
                  child: Row(
                    children: [
                      Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: tagColorFromHex(group.color),
                          shape: BoxShape.circle,
                        ),
                        margin: const EdgeInsets.only(right: 8),
                      ),
                      Expanded(
                        child: Text(group.name,
                            style: const TextStyle(fontSize: 12.5)),
                      ),
                      if (item.groupId == group.id)
                        const Icon(Icons.check,
                            size: 14, color: AppTheme.primaryColor),
                    ],
                  ),
                ),
              ),
            ];
          },
          onSelected: (value) async {
            await provider.assignItemToGroup(
              item.id,
              value.isEmpty ? null : value,
            );
          },
        );
      },
    );
  }
}

// Generic prompt chip for main display
class _PromptChip extends StatelessWidget {
  final String promptName;
  final dynamic value;
  final bool isDark;

  const _PromptChip({
    required this.promptName,
    required this.value,
    required this.isDark,
  });

  IconData _getIconForPrompt(String name) {
    switch (name.toLowerCase()) {
      case 'action':
        return Icons.bolt;
      case 'tags':
        return Icons.tag;
      case 'summary':
        return Icons.summarize;
      default:
        return Icons.auto_awesome;
    }
  }

  MaterialColor _getColorForPrompt(String name) {
    switch (name.toLowerCase()) {
      case 'action':
        return Colors.orange;
      case 'tags':
        return Colors.blue;
      case 'summary':
        return Colors.green;
      default:
        return Colors.purple;
    }
  }

  String _formatValue(dynamic value) {
    if (value is List) {
      return value.join(', ');
    }
    return value.toString();
  }

  @override
  Widget build(BuildContext context) {
    final icon = _getIconForPrompt(promptName);
    final color = _getColorForPrompt(promptName);
    final displayText = _formatValue(value);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.15 : 0.1),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.4), width: 0.5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              icon,
              size: 12,
              color: isDark ? color.shade300 : color.shade700,
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 0.5),
              child: Text(
                displayText,
                style: TextStyle(
                  fontSize: 10,
                  color: isDark ? color.shade300 : color.shade900,
                  fontWeight: FontWeight.w500,
                  height: 1.2,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// Image preview widget for file attachments (screenshots)
class _ImagePreview extends StatelessWidget {
  final String imageUrl;
  final bool isDark;
  final bool isGridView;

  const _ImagePreview({
    required this.imageUrl,
    required this.isDark,
    this.isGridView = false,
  });

  @override
  Widget build(BuildContext context) {
    return isGridView
        ? Stack(
            fit: StackFit.expand,
            children: [
              Image.network(
                imageUrl,
                fit: BoxFit.cover,
                loadingBuilder: (context, child, loadingProgress) {
                  if (loadingProgress == null) return child;
                  return Container(
                    color: isDark
                        ? AppTheme.surfaceElevatedDark
                        : AppTheme.borderLight,
                    child: Center(
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        value: loadingProgress.expectedTotalBytes != null
                            ? loadingProgress.cumulativeBytesLoaded /
                                loadingProgress.expectedTotalBytes!
                            : null,
                      ),
                    ),
                  );
                },
                errorBuilder: (context, error, stackTrace) {
                  print('⚠️ Image load error ($imageUrl): $error');
                  return Container(
                    color: isDark
                        ? AppTheme.surfaceElevatedDark
                        : AppTheme.borderLight,
                    child: const Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.broken_image_outlined,
                          size: 24,
                          color: AppTheme.iconMutedDark,
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Image unavailable',
                          style: TextStyle(
                            fontSize: 10,
                            color: AppTheme.textFaint,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
              // Image indicator overlay
              Positioned(
                top: 6,
                right: 6,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                  decoration: BoxDecoration(
                    color: AppTheme.baseDark.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.12),
                      width: 0.6,
                    ),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.image_outlined,
                          size: 11, color: AppTheme.textBright),
                      SizedBox(width: 4),
                      Text(
                        'Screenshot',
                        style: TextStyle(
                          fontSize: 9.5,
                          color: AppTheme.textBright,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 0.1,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          )
        : AspectRatio(
            aspectRatio:
                16 / 9, // Standard aspect ratio for images in list view
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.network(
                  imageUrl,
                  fit: BoxFit.cover,
                  loadingBuilder: (context, child, loadingProgress) {
                    if (loadingProgress == null) return child;
                    return Container(
                      color: isDark
                          ? AppTheme.surfaceElevatedDark
                          : AppTheme.borderLight,
                      child: Center(
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          value: loadingProgress.expectedTotalBytes != null
                              ? loadingProgress.cumulativeBytesLoaded /
                                  loadingProgress.expectedTotalBytes!
                              : null,
                        ),
                      ),
                    );
                  },
                  errorBuilder: (context, error, stackTrace) {
                    print('⚠️ Image load error list view ($imageUrl): $error');
                    return Container(
                      color: isDark
                          ? AppTheme.surfaceElevatedDark
                          : AppTheme.borderLight,
                      child: const Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.broken_image_outlined,
                            size: 24,
                            color: AppTheme.iconMutedDark,
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Image unavailable',
                            style: TextStyle(
                              fontSize: 10,
                              color: AppTheme.textFaint,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                // Image indicator overlay
                Positioned(
                  top: 6,
                  right: 6,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: AppTheme.baseDark.withValues(alpha: 0.78),
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.12),
                        width: 0.6,
                      ),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.image_outlined,
                            size: 11, color: AppTheme.textBright),
                        SizedBox(width: 4),
                        Text(
                          'Screenshot',
                          style: TextStyle(
                            fontSize: 9.5,
                            color: AppTheme.textBright,
                            fontWeight: FontWeight.w500,
                            letterSpacing: 0.1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
  }
}

// Simple tooltip manager - prevents flickering with aggressive debouncing
class _TooltipManager {
  static final _TooltipManager _instance = _TooltipManager._internal();
  factory _TooltipManager() => _instance;
  _TooltipManager._internal();

  OverlayEntry? _currentOverlay;
  Timer? _hideTimer;
  Timer? _showTimer;
  bool _isShowing = false;
  String? _currentMessage; // Track current message to avoid recreating

  bool get isShowing => _isShowing;

  void show(
    BuildContext context,
    String message,
    double maxWidth,
    Offset position,
    bool preferBelow, {
    Size anchorSize = Size.zero,
  }) {
    // Cancel any pending hide timer
    _hideTimer?.cancel();
    _hideTimer = null;

    // Cancel any pending show timer
    _showTimer?.cancel();

    // If already showing the same message, don't recreate
    if (_isShowing && _currentOverlay != null && _currentMessage == message) {
      return;
    }

    // Schedule show with a small delay to debounce rapid calls
    _showTimer = Timer(const Duration(milliseconds: 50), () {
      _showImmediate(context, message, maxWidth, position, preferBelow,
          anchorSize: anchorSize);
    });
  }

  void _showImmediate(
    BuildContext context,
    String message,
    double maxWidth,
    Offset position,
    bool preferBelow, {
    Size anchorSize = Size.zero,
  }) {
    // Hide any existing tooltip first
    _hideImmediate();

    _isShowing = true;
    _currentMessage = message;

    try {
      // Place the tooltip BESIDE the anchor — right when there is more room
      // there, otherwise left — so it never covers the card being hovered.
      // Falls back to the legacy below/above placement only when neither
      // side fits the full maxWidth (e.g. narrow side-dock orientation).
      double? left;
      double? right;
      double top = position.dy;
      final RenderBox? overlayBox =
          Overlay.of(context).context.findRenderObject() as RenderBox?;
      final double overlayWidth = overlayBox?.size.width ?? 0;
      final double overlayHeight = overlayBox?.size.height ?? 0;
      const double gap = 10;
      final double anchorWidth = anchorSize.width;
      final double anchorRight = position.dx + anchorWidth;
      final bool canPlaceRight =
          overlayWidth > 0 && anchorRight + gap + maxWidth <= overlayWidth - 2;
      final bool canPlaceLeft =
          overlayWidth > 0 && position.dx - gap - maxWidth >= 2;
      if (canPlaceRight) {
        left = anchorRight + gap;
      } else if (canPlaceLeft) {
        // Right-align the tooltip against the anchor's left edge.
        right = overlayWidth - position.dx + gap;
      } else {
        // Legacy fallback: below with a gap, or well above the element.
        left = position.dx;
        top = preferBelow ? position.dy + 30 : position.dy - 120;
      }
      // Keep the tooltip vertically inside the window.
      if (overlayHeight > 80) {
        if (top < 6) top = 6;
        if (top > overlayHeight - 60) top = overlayHeight - 60;
      }

      _currentOverlay = OverlayEntry(
        builder: (context) => Positioned(
          left: left,
          right: right,
          top: top,
          child: Material(
            color: Colors.transparent,
            child: MouseRegion(
              // Allow mouse to enter tooltip area without hiding it
              onEnter: (_) {
                // Cancel any pending hide when mouse enters tooltip
                _hideTimer?.cancel();
                _hideTimer = null;
              },
              onExit: (_) {
                // Only hide when mouse leaves tooltip area
                hide();
              },
              child: Container(
                constraints: BoxConstraints(maxWidth: maxWidth),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: AppTheme.baseDark.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  message,
                  style:
                      const TextStyle(color: AppTheme.textBright, fontSize: 12),
                  softWrap: true,
                ),
              ),
            ),
          ),
        ),
      );

      Overlay.of(context).insert(_currentOverlay!);
    } catch (e) {
      _isShowing = false;
      _currentMessage = null;
    }
  }

  void _hideImmediate() {
    _hideTimer?.cancel();
    _hideTimer = null;
    _showTimer?.cancel();
    _showTimer = null;

    if (_isShowing && _currentOverlay != null) {
      try {
        _currentOverlay!.remove();
      } catch (_) {
        // Overlay already removed
      }
      _currentOverlay = null;
      _isShowing = false;
      _currentMessage = null;
    }
  }

  void hide({bool immediate = false}) {
    if (immediate) {
      _hideImmediate();
      return;
    }
    // Aggressive debounce hide to prevent flickering when mouse moves between wrapped lines
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 500), () {
      _hideImmediate();
    });
  }
}

// Custom tooltip with constrained width - simple and reliable
class _ConstrainedTooltip extends StatefulWidget {
  final String message;
  final double maxWidth;
  final Duration waitDuration;
  final bool preferBelow;
  final Widget child;

  const _ConstrainedTooltip({
    required this.message,
    this.maxWidth = 200,
    this.waitDuration = const Duration(milliseconds: 500),
    this.preferBelow = false,
    required this.child,
  });

  @override
  State<_ConstrainedTooltip> createState() => _ConstrainedTooltipState();
}

class _ConstrainedTooltipState extends State<_ConstrainedTooltip> {
  final _tooltipManager = _TooltipManager();
  Timer? _showTimer;
  bool _isHovering = false;
  bool _hasShown = false; // Track if we've shown once to prevent rapid re-shows

  void _showTooltip(BuildContext context) {
    if (!mounted || !_isHovering) return;

    final RenderBox? renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null || !mounted) return;

    final Offset position = renderBox.localToGlobal(Offset.zero);
    _tooltipManager.show(
      context,
      widget.message,
      widget.maxWidth,
      position,
      widget.preferBelow,
      anchorSize: renderBox.size,
    );
    _hasShown = true;
  }

  void _hideTooltip() {
    _showTimer?.cancel();
    _showTimer = null;
    _isHovering = false;
    _hasShown = false;
    _tooltipManager.hide();
  }

  @override
  void dispose() {
    _showTimer?.cancel();
    _tooltipManager.hide(immediate: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) {
        // Only schedule show if we haven't shown yet
        if (!_hasShown) {
          _isHovering = true;
          _showTimer?.cancel();
          _showTimer = Timer(widget.waitDuration, () {
            if (mounted && _isHovering && !_hasShown) {
              _showTooltip(context);
            }
          });
        }
      },
      onExit: (_) {
        // Clear hovering state and hide
        _isHovering = false;
        _hasShown = false;
        _hideTooltip();
      },
      // Use opaque to ensure stable hover detection even with wrapped text
      hitTestBehavior: HitTestBehavior.opaque,
      // Prevent child widgets from interfering with hover detection
      child: widget.child,
    );
  }
}

/// Dropdown menu button offering instant single-click string transformations.
class _QuickActionsButton extends StatelessWidget {
  final ClipboardItem item;
  final bool isGridView;

  const _QuickActionsButton({
    required this.item,
    required this.isGridView,
  });

  @override
  Widget build(BuildContext context) {
    final text = item.displayContent;
    final isUrl = text.startsWith('http://') || text.startsWith('https://');
    final isJson = text.trim().startsWith('{') || text.trim().startsWith('[');
    final cellSize = isGridView ? 20.0 : 22.0;
    final iconSize = isGridView ? 12.5 : 13.5;

    return PopupMenuButton<String>(
      tooltip: 'Quick Actions',
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 160),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: SizedBox(
        width: cellSize,
        height: cellSize,
        child: Center(
          child: Icon(
            Icons.bolt_rounded,
            size: iconSize,
            color: AppTheme.amberColor,
          ),
        ),
      ),
      itemBuilder: (ctx) => [
        const PopupMenuItem(
          value: 'add_todo',
          height: 32,
          child: Row(
            children: [
              Icon(Icons.checklist_rtl, size: 14),
              SizedBox(width: 8),
              Text('Add to TODO', style: TextStyle(fontSize: 12)),
            ],
          ),
        ),
        const PopupMenuDivider(height: 8),
        if (isUrl)
          const PopupMenuItem(
            value: 'strip_tracking',
            height: 32,
            child: Row(
              children: [
                Icon(Icons.link_off_rounded, size: 14),
                SizedBox(width: 8),
                Text('Strip URL Tracking', style: TextStyle(fontSize: 12)),
              ],
            ),
          ),
        if (isJson) ...[
          const PopupMenuItem(
            value: 'prettify_json',
            height: 32,
            child: Row(
              children: [
                Icon(Icons.format_align_left_rounded, size: 14),
                SizedBox(width: 8),
                Text('Prettify JSON', style: TextStyle(fontSize: 12)),
              ],
            ),
          ),
          const PopupMenuItem(
            value: 'minify_json',
            height: 32,
            child: Row(
              children: [
                Icon(Icons.compress_rounded, size: 14),
                SizedBox(width: 8),
                Text('Minify JSON', style: TextStyle(fontSize: 12)),
              ],
            ),
          ),
        ],
        const PopupMenuItem(
          value: 'escape_string',
          height: 32,
          child: Row(
            children: [
              Icon(Icons.code_rounded, size: 14),
              SizedBox(width: 8),
              Text('Escape for Code', style: TextStyle(fontSize: 12)),
            ],
          ),
        ),
      ],
      onSelected: (action) {
        final service = QuickActionService.instance;
        QuickActionResult result;
        switch (action) {
          case 'add_todo':
            _addToTodo(context);
            return;
          case 'strip_tracking':
            result = service.stripUrlTracking(text);
            break;
          case 'prettify_json':
            result = service.prettifyJson(text);
            break;
          case 'minify_json':
            result = service.minifyJson(text);
            break;
          case 'escape_string':
            result = service.escapeForStringLiteral(text);
            break;
          default:
            return;
        }

        // Copy transformed result to clipboard and notify
        Clipboard.setData(ClipboardData(text: result.transformedText));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${result.actionName}: ${result.description} (Copied!)'),
            duration: const Duration(seconds: 2),
            backgroundColor: AppTheme.primaryColor,
          ),
        );
      },
    );
  }

  /// Saves this clip as a task. Uses the todo provider when the caller is
  /// mounted under it; older widget trees (and some screens) do not provide
  /// one, so a missing provider is reported instead of crashing the card.
  void _addToTodo(BuildContext context) {
    final todos = context.read<TodoProvider?>();
    if (todos == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('TODO list unavailable in this window'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    final text = item.displayContent;
    final title = TodoItem.titleFromContent(text);
    todos.addTodo(
      title: title,
      content: text,
      clipId: item.id,
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Added to TODO: $title'),
        duration: const Duration(seconds: 2),
      ),
    );
  }
}
