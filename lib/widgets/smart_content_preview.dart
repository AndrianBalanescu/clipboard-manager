import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/clipboard_item.dart';
import '../providers/view_provider.dart';
import '../utils/content_type_detector.dart';
import '../utils/theme.dart';
import 'url_preview_card.dart';
import 'code_block_preview.dart';

/// Smart content preview that detects content type and renders appropriately
class SmartContentPreview extends StatelessWidget {
  final String content;
  final bool isDark;
  final bool isGridView;
  final int? maxLines;
  final ClipboardItem? item;

  const SmartContentPreview({
    super.key,
    required this.content,
    required this.isDark,
    this.isGridView = false,
    this.maxLines,
    this.item,
  });

  @override
  Widget build(BuildContext context) {
    final contentType = ContentTypeDetector.detect(content);
    final viewProvider = context.watch<ViewProvider?>();
    final showUrlPreviews = viewProvider?.showUrlPreviews ?? true;

    switch (contentType) {
      case ContentType.url:
        if (!showUrlPreviews) {
          return _PlainTextPreview(
            text: content,
            isDark: isDark,
            maxLines: maxLines,
          );
        }
        return UrlPreviewCard(
          url: content.trim(),
          isDark: isDark,
          isGridView: isGridView,
          item: item,
        );

      case ContentType.code:
        return CodeBlockPreview(
          code: content,
          isDark: isDark,
          isGridView: isGridView,
          maxLines: maxLines,
        );

      case ContentType.json:
        return CodeBlockPreview(
          code: content,
          language: 'json',
          isDark: isDark,
          isGridView: isGridView,
          maxLines: maxLines,
        );

      case ContentType.email:
        return _EmailPreview(
          email: content.trim(),
          isDark: isDark,
        );

      case ContentType.filePath:
        return _PlainTextPreview(
          text: content,
          isDark: isDark,
          maxLines: maxLines,
        );

      case ContentType.plain:
        return _PlainTextPreview(
          text: content,
          isDark: isDark,
          maxLines: maxLines,
        );
    }
  }
}

class _PlainTextPreview extends StatelessWidget {
  final String text;
  final bool isDark;
  final int? maxLines;

  const _PlainTextPreview({
    required this.text,
    required this.isDark,
    this.maxLines,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          height: 1.38,
          color: isDark ? AppTheme.textBright : const Color(0xFF1F2937),
          fontWeight: FontWeight.w400,
        ),
        maxLines: maxLines,
        overflow: maxLines != null ? TextOverflow.ellipsis : null,
      ),
    );
  }
}

class _EmailPreview extends StatelessWidget {
  final String email;
  final bool isDark;

  const _EmailPreview({
    required this.email,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
      child: Row(
        children: [
          const Icon(
            Icons.email_outlined,
            size: 15,
            color: AppTheme.primaryColor,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              email,
              style: TextStyle(
                fontSize: 12,
                color: isDark ? AppTheme.textBright : const Color(0xFF1F2937),
                fontWeight: FontWeight.w500,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
