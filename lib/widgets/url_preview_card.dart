import 'package:flutter/material.dart';
import '../utils/theme.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/clipboard_item.dart';
import '../models/url_metadata.dart';
import '../services/url_metadata_service.dart';

/// Redesigned modern link preview card with prefetching, logo/favicon display,
/// clean domain badges, page titles, and OpenGraph thumbnails.
class UrlPreviewCard extends StatefulWidget {
  final String url;
  final bool isDark;
  final bool isGridView;
  final ClipboardItem? item;
  final UrlMetadata? initialMetadata;

  const UrlPreviewCard({
    super.key,
    required this.url,
    required this.isDark,
    this.isGridView = false,
    this.item,
    this.initialMetadata,
  });

  @override
  State<UrlPreviewCard> createState() => _UrlPreviewCardState();
}

class _UrlPreviewCardState extends State<UrlPreviewCard> {
  UrlMetadata? _metadata;
  int _faviconCandidateIndex = 0;
  late List<String> _faviconCandidates;
  bool _isHoveringOpen = false;

  @override
  void initState() {
    super.initState();
    _faviconCandidates = UrlMetadataService.buildFaviconCandidates(widget.url);

    // 1. Check initial metadata or item's saved metadata
    _metadata = widget.initialMetadata ??
        widget.item?.urlMetadata ??
        UrlMetadataService.instance.getCached(widget.url);

    // 2. Listen to UrlMetadataService for updates
    UrlMetadataService.instance.addListener(_onServiceUpdate);

    // 3. Trigger prefetch safely after the first frame if not cached yet
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_metadata == null || _metadata!.title.isEmpty) {
        UrlMetadataService.instance.prefetch(
          widget.url,
          recordId: widget.item?.id,
        );
      }
    });
  }

  @override
  void didUpdateWidget(covariant UrlPreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url || oldWidget.item != widget.item) {
      _faviconCandidateIndex = 0;
      _faviconCandidates = UrlMetadataService.buildFaviconCandidates(widget.url);
      _metadata = widget.initialMetadata ??
          widget.item?.urlMetadata ??
          UrlMetadataService.instance.getCached(widget.url);
    }
  }

  @override
  void dispose() {
    UrlMetadataService.instance.removeListener(_onServiceUpdate);
    super.dispose();
  }

  void _onServiceUpdate() {
    if (!mounted) return;
    final updated = UrlMetadataService.instance.getCached(widget.url);
    if (updated != null && updated != _metadata) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {
            _metadata = updated;
          });
        }
      });
    }
  }

  Future<void> _launchUrl() async {
    try {
      final normalized = UrlMetadataService.normalizeUrl(widget.url);
      final uri = Uri.parse(normalized);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (_) {}
  }

  bool _isSvg(String url) {
    return url.toLowerCase().split('?').first.endsWith('.svg');
  }

  String get _currentFaviconUrl {
    if (_metadata?.faviconUrl != null &&
        _faviconCandidateIndex == 0 &&
        !_isSvg(_metadata!.faviconUrl!)) {
      return _metadata!.faviconUrl!;
    }
    if (_faviconCandidateIndex < _faviconCandidates.length) {
      final candidate = _faviconCandidates[_faviconCandidateIndex];
      if (!_isSvg(candidate)) return candidate;
    }
    return _faviconCandidates.first;
  }

  void _onFaviconError() {
    if (mounted && _faviconCandidateIndex < _faviconCandidates.length - 1) {
      setState(() {
        _faviconCandidateIndex++;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isGridView) {
      return _buildGridView();
    }
    return _buildListView();
  }

  // ── Grid View: Dense, rich 100px-tall card ──
  Widget _buildGridView() {
    final isDark = widget.isDark;
    final domain = _metadata?.displayDomain ??
        UrlMetadataService.extractDomain(widget.url);
    final title = _metadata?.displayTitle ?? domain;
    final hasTitle = _metadata?.title != null && _metadata!.title.isNotEmpty;

    final bgColor = isDark
        ? AppTheme.cardDark
        : AppTheme.cardLight;

    return Container(
      constraints: const BoxConstraints(maxHeight: 100),
      color: bgColor,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Top Row: Favicon Logo + Domain badge + External link button
          Row(
            children: [
              _buildFavicon(size: 18),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  domain,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: isDark
                        ? AppTheme.primaryColor
                        : const Color(0xFF4338CA),
                    letterSpacing: -0.2,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 4),
              _buildOpenExternalButton(size: 14),
            ],
          ),

          // Middle: Page Title (max 2 lines)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: hasTitle ? FontWeight.w600 : FontWeight.w500,
                  height: 1.28,
                  color: isDark
                      ? AppTheme.textBright
                      : const Color(0xFF0F172A),
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),

          // Bottom: Subtle URL path / snippet
          Text(
            _formatDisplaySnippet(),
            style: const TextStyle(
              fontSize: 10,
              color: AppTheme.textSecondary,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  // ── List View: Horizontal wide card with thumbnail ──
  Widget _buildListView() {
    final isDark = widget.isDark;
    final domain = _metadata?.displayDomain ??
        UrlMetadataService.extractDomain(widget.url);
    final title = _metadata?.displayTitle ?? domain;
    final description = _metadata?.description;
    final imageUrl = _metadata?.imageUrl;

    final bgColor = isDark
        ? const Color(0xFF1E2533)
        : const Color(0xFFF8FAFC);

    return Container(
      color: bgColor,
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Left: Large Squircle Logo
          _buildFavicon(size: 32, squircle: true),
          const SizedBox(width: 12),

          // Middle: Domain, Title, Description, URL
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Domain & Site Name header
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF1E3A8A).withValues(alpha: 0.5)
                            : const Color(0xFFDBEAFE),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        domain,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: isDark
                              ? const Color(0xFF93C5FD)
                              : const Color(0xFF1D4ED8),
                        ),
                      ),
                    ),
                    if (_metadata?.siteName != null &&
                        _metadata!.siteName!.isNotEmpty &&
                        _metadata!.siteName != domain) ...[
                      const SizedBox(width: 6),
                      Text(
                        '• ${_metadata!.siteName!}',
                        style: TextStyle(
                          fontSize: 11,
                          color: isDark
                              ? const Color(0xFF9CA3AF)
                              : const Color(0xFF64748B),
                        ),
                      ),
                    ],
                    const Spacer(),
                    _buildOpenExternalButton(size: 16),
                  ],
                ),
                const SizedBox(height: 6),

                // Title
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    height: 1.3,
                    color: isDark
                        ? const Color(0xFFF9FAFB)
                        : const Color(0xFF111827),
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),

                // Description (if present)
                if (description != null && description.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    description,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.3,
                      color: isDark
                          ? const Color(0xFF9CA3AF)
                          : const Color(0xFF4B5563),
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],

                // URL link
                const SizedBox(height: 6),
                Text(
                  widget.url,
                  style: TextStyle(
                    fontSize: 10,
                    fontFamily: 'monospace',
                    color: isDark
                        ? const Color(0xFF60A5FA)
                        : const Color(0xFF2563EB),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),

          // Right: OG Preview Thumbnail (if available)
          if (imageUrl != null && imageUrl.isNotEmpty && !_isSvg(imageUrl)) ...[
            const SizedBox(width: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.network(
                imageUrl,
                width: 76,
                height: 56,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── Favicon Widget with automatic multi-source fallback ──
  Widget _buildFavicon({required double size, bool squircle = false}) {
    final isDark = widget.isDark;
    final containerSize = squircle ? size + 10 : size + 4;
    final radius = squircle ? 8.0 : 4.0;

    return Container(
      width: containerSize,
      height: containerSize,
      decoration: BoxDecoration(
        color: isDark ? AppTheme.surfaceElevatedDark : AppTheme.cardLight,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: isDark ? const Color(0xFF374151) : const Color(0xFFE5E7EB),
          width: 0.8,
        ),
        boxShadow: squircle
            ? [
                BoxShadow(
                  color: AppTheme.baseDark.withValues(alpha: 0.08),
                  blurRadius: 3,
                  offset: const Offset(0, 1),
                ),
              ]
            : null,
      ),
      alignment: Alignment.center,
      child: _isSvg(_currentFaviconUrl)
          ? Icon(
              Icons.language_rounded,
              size: size * 0.85,
              color: isDark ? const Color(0xFF93C5FD) : const Color(0xFF3B82F6),
            )
          : Image.network(
              _currentFaviconUrl,
              width: size,
              height: size,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) {
                // Schedule after build: calling setState synchronously inside
                // errorBuilder (which runs during build) throws
                // setState() or markNeedsBuild() called during build.
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _onFaviconError();
                });
                return Icon(
                  Icons.language_rounded,
                  size: size * 0.85,
                  color: isDark ? const Color(0xFF93C5FD) : const Color(0xFF3B82F6),
                );
              },
            ),
    );
  }

  // ── Clickable External Link Button ──
  Widget _buildOpenExternalButton({required double size}) {
    final isDark = widget.isDark;

    return MouseRegion(
      onEnter: (_) => setState(() => _isHoveringOpen = true),
      onExit: (_) => setState(() => _isHoveringOpen = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: _launchUrl,
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: _isHoveringOpen
                ? (isDark ? const Color(0xFF374151) : const Color(0xFFE2E8F0))
                : Colors.transparent,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Tooltip(
            message: 'Open in browser',
            child: Icon(
              Icons.arrow_outward_rounded,
              size: size,
              color: isDark
                  ? (_isHoveringOpen
                      ? const Color(0xFF60A5FA)
                      : const Color(0xFF9CA3AF))
                  : (_isHoveringOpen
                      ? const Color(0xFF1D4ED8)
                      : const Color(0xFF64748B)),
            ),
          ),
        ),
      ),
    );
  }

  String _formatDisplaySnippet() {
    try {
      final uri = Uri.parse(UrlMetadataService.normalizeUrl(widget.url));
      if (uri.path.isNotEmpty && uri.path != '/') {
        final cleanPath = uri.path.replaceAll(RegExp(r'^/+|/+$'), '');
        if (cleanPath.isNotEmpty) {
          return cleanPath;
        }
      }
    } catch (_) {}
    return widget.url;
  }
}
