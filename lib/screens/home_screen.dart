import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';
import 'package:screen_retriever/screen_retriever.dart';
import '../models/dock_layout.dart';
import '../models/todo_item.dart';
import '../providers/clipboard_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/view_provider.dart';
import '../providers/todo_provider.dart';
import '../services/clipboard_service.dart';
import '../utils/theme.dart';
import '../widgets/clipboard_filter_panel.dart';
import '../widgets/clipboard_grid_view.dart';
import '../widgets/diagnostics_panel.dart';
import 'item_detail_screen.dart';
import 'settings_window.dart';
import 'snippets_screen.dart';
import 'statistics_screen.dart';
import 'tags_screen.dart';
import 'todos_screen.dart';
import 'history_cleanup_wizard.dart';
import 'smart_command_bar.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WindowListener {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final FocusNode _shortcutsFocusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final cp = context.read<ClipboardProvider>();
      final vp = context.read<ViewProvider>();
      cp.refresh();
      // TextField's controller is intentionally not persisted, so do not let
      // an old native/macOS search restoration leave the fresh provider with
      // an empty clipboard filter after a restart.
      _searchController.clear();
      cp.setSearchQuery(null);
      // Sync persisted paste-stack order into the clipboard provider
      final order = vp.pasteStackOrder == 'lifo'
          ? PasteStackOrder.lifo
          : PasteStackOrder.fifo;
      cp.setPasteStackOrder(order);
      // Sync persisted active workspace into clipboard service + filter
      _syncWorkspace(vp, cp);
      _searchFocusNode.requestFocus();
    });
  }

  @override
  void onWindowFocus() {
    if (mounted) {
      _searchFocusNode.requestFocus();
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final maxScroll = _scrollController.position.maxScrollExtent;
    final currentScroll = _scrollController.position.pixels;
    if (maxScroll - currentScroll <= 300) {
      final cp = context.read<ClipboardProvider>();
      if (!cp.isLoading && cp.hasMore) {
        cp.loadMore();
      }
    }
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    _scrollController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _shortcutsFocusNode.dispose();
    super.dispose();
  }

  void _syncWorkspace(ViewProvider vp, ClipboardProvider cp) {
    final wsId = vp.activeWorkspaceId;
    cp.clipboardService.setActiveGroupId(wsId);
    cp.setFilterGroupId(wsId);
  }

  void _openSettings(BuildContext context) {
    SettingsWindow.open();
  }

  Future<void> _toggleFullScreen(ViewProvider viewProvider) async {
    final nextFullScreen = !viewProvider.isFullScreen;
    viewProvider.toggleFullScreen();
    try {
      final primaryDisplay = await screenRetriever.getPrimaryDisplay();
      final screenWidth =
          primaryDisplay.visibleSize?.width ?? primaryDisplay.size.width;
      final screenHeight =
          primaryDisplay.visibleSize?.height ?? primaryDisplay.size.height;
      final screenX = primaryDisplay.visiblePosition?.dx ?? 0.0;
      final screenY = primaryDisplay.visiblePosition?.dy ?? 0.0;

      final bounds = dockBounds(
        orientation: viewProvider.dockOrientation,
        visibleFrame:
            Rect.fromLTWH(screenX, screenY, screenWidth, screenHeight),
        isFullScreen: nextFullScreen,
      );
      final size = bounds.size;

      await windowManager.setSize(size);
      await windowManager.setMinimumSize(size);
      await windowManager.setMaximumSize(size);
      await windowManager.setResizable(false);
      await windowManager.setPosition(bounds.topLeft);
    } catch (e) {
      debugPrint('⚠️ Error toggling full screen: $e');
    }
  }

  /// Opens a secondary screen. Hiding the panel first avoids leaving a
  /// full-screen route behind a window that auto-hides on blur.
  void _pushScreen(BuildContext context, Widget screen) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
  }

  /// Esc: first exits selection mode, then hides the panel unless pinned.
  /// This is the only Escape handler in the main engine — dialogs keep their
  /// own Escape handling because they live on a separate focus scope.
  void _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return;
    if (event.logicalKey != LogicalKeyboardKey.escape) return;
    final provider = context.read<ClipboardProvider>();
    if (provider.selectionMode) {
      provider.toggleSelectionMode();
      return;
    }
    final viewProvider = context.read<ViewProvider>();
    if (!viewProvider.isPinned) {
      windowManager.hide();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final provider = context.watch<ClipboardProvider>();
    final viewProvider = context.watch<ViewProvider>();

    return KeyboardListener(
      focusNode: _shortcutsFocusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          children: [
            Container(
              decoration: BoxDecoration(
                color: isDark ? AppTheme.baseDark : AppTheme.surfaceLight,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
                  width: 1.0,
                ),
                boxShadow: [
                  BoxShadow(
                    color: AppTheme.baseDark
                        .withValues(alpha: isDark ? 0.55 : 0.20),
                    blurRadius: 32,
                    spreadRadius: 4,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  // ── Unified Top Command / Header Bar ──
                  _buildUnifiedHeader(context, provider, viewProvider, isDark),

                  // ── Batch Action Bar (if active) ──
                  _buildBatchActionBar(context),

                  // ── Main Content / Grid Area ──
                  Expanded(
                    child: provider.isLoading && provider.items.isEmpty
                        ? const Center(
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : provider.filteredItems.isEmpty &&
                                provider.error != null
                            ? Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.cloud_off_outlined),
                                    const SizedBox(height: 8),
                                    const Text(
                                        'Could not load clipboard history'),
                                    const SizedBox(height: 4),
                                    Text(
                                      provider.error!,
                                      textAlign: TextAlign.center,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style:
                                          Theme.of(context).textTheme.bodySmall,
                                    ),
                                    const SizedBox(height: 8),
                                    TextButton(
                                      onPressed: provider.refresh,
                                      child: const Text('Retry'),
                                    ),
                                  ],
                                ),
                              )
                            : provider.filteredItems.isEmpty &&
                                    provider.searchQuery != null &&
                                    provider.hasMore
                                ? _buildSearchPageState(provider)
                                : provider.filteredItems.isEmpty
                                    ? _buildEmptyState(isDark, provider)
                                    : RefreshIndicator(
                                        onRefresh: () => provider.refresh(),
                                        child: Stack(
                                          children: [
                                            ClipboardGridView(
                                              scrollController:
                                                  _scrollController,
                                              items: provider.filteredItems,
                                              onItemDetail: (item) {
                                                Navigator.push(
                                                  context,
                                                  MaterialPageRoute(
                                                    builder: (_) =>
                                                        ItemDetailScreen(
                                                            item: item),
                                                  ),
                                                );
                                              },
                                              onItemEdit: (item) {
                                                Navigator.push(
                                                  context,
                                                  MaterialPageRoute(
                                                    builder: (_) =>
                                                        ItemDetailScreen(
                                                      item: item,
                                                      startInEditMode: true,
                                                    ),
                                                  ),
                                                );
                                              },
                                              onItemCopy: (item) {
                                                provider.copyItem(item);
                                                if (!viewProvider.isPinned) {
                                                  windowManager.hide();
                                                } else {
                                                  ScaffoldMessenger.of(context)
                                                      .showSnackBar(
                                                    const SnackBar(
                                                      content: Text(
                                                          'Copied to clipboard'),
                                                      duration: Duration(
                                                          milliseconds: 900),
                                                      behavior: SnackBarBehavior
                                                          .floating,
                                                    ),
                                                  );
                                                }
                                              },
                                              onItemDelete: (id) =>
                                                  provider.deleteItem(id),
                                            ),
                                            if (provider.filteredItems.length >=
                                                    200 ||
                                                (provider.searchQuery
                                                            ?.isEmpty ??
                                                        true) &&
                                                    provider.hasMore ||
                                                provider.isLoadingMore)
                                              Positioned(
                                                left: 0,
                                                right: 0,
                                                bottom: 54,
                                                child: Center(
                                                  child: Material(
                                                    color: Theme.of(context)
                                                        .colorScheme
                                                        .surface
                                                        .withValues(
                                                            alpha: 0.92),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            20),
                                                    elevation: 3,
                                                    child: Padding(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 10,
                                                          vertical: 2),
                                                      child: Row(
                                                        mainAxisSize:
                                                            MainAxisSize.min,
                                                        children: [
                                                          if (provider
                                                              .isLoadingMore)
                                                            const SizedBox(
                                                              width: 14,
                                                              height: 14,
                                                              child:
                                                                  CircularProgressIndicator(
                                                                      strokeWidth:
                                                                          2),
                                                            )
                                                          else
                                                            const Icon(
                                                                Icons
                                                                    .more_horiz,
                                                                size: 16),
                                                          const SizedBox(
                                                              width: 6),
                                                          Flexible(
                                                            child: Text(
                                                              provider.isLoadingMore
                                                                  ? 'Loading more clips…'
                                                                  : 'More history available',
                                                              maxLines: 1,
                                                              overflow:
                                                                  TextOverflow
                                                                      .ellipsis,
                                                              style: Theme.of(
                                                                      context)
                                                                  .textTheme
                                                                  .labelSmall,
                                                            ),
                                                          ),
                                                          if ((provider
                                                                      .searchQuery
                                                                      ?.isEmpty ??
                                                                  true) &&
                                                              provider
                                                                  .hasMore &&
                                                              !provider
                                                                  .isLoadingMore)
                                                            TextButton(
                                                              onPressed:
                                                                  provider
                                                                      .loadMore,
                                                              child: const Text(
                                                                  'Load more'),
                                                            ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                  ),
                ],
              ),
            ),
            // ── Bottom-left observability launcher (Stats/Net/Logs) ──
            const Positioned(
              left: 10,
              bottom: 6,
              child: DiagnosticsBar(),
            ),
          ],
        ),
      ),
    );
  }

  // ── Unified Top Header Bar Component ──
  // Modern sleek top command bar containing centered search notch, quick filters, and controls
  Widget _buildUnifiedHeader(
    BuildContext context,
    ClipboardProvider provider,
    ViewProvider viewProvider,
    bool isDark,
  ) {
    final settings = context.watch<SettingsProvider>();
    final dividerColor = isDark ? AppTheme.borderDark : AppTheme.borderLight;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 720;
        return _buildHeaderRow(
          context,
          provider,
          viewProvider,
          settings,
          isDark,
          dividerColor,
          compact: isCompact,
          maxWidth: constraints.maxWidth,
        );
      },
    );
  }

  Widget _buildHeaderRow(
    BuildContext context,
    ClipboardProvider provider,
    ViewProvider viewProvider,
    SettingsProvider settings,
    bool isDark,
    Color dividerColor, {
    required bool compact,
    required double maxWidth,
  }) {
    if (compact) {
      // Compact / Side Dock Header Layout
      return Stack(
        children: [
          Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: isDark ? AppTheme.surfaceDark : AppTheme.surfaceLight,
          border: Border(bottom: BorderSide(color: dividerColor, width: 1)),
        ),
        child: Row(
          children: [
            // Centered Search Notch input
            Expanded(
              child: _buildSearchNotch(
                provider: provider,
                settings: settings,
                isDark: isDark,
                dividerColor: dividerColor,
              ),
            ),
            const SizedBox(width: 4),

            // Filter button
            _buildCustomPill(
              label: "Filter",
              icon: Icons.filter_list_rounded,
              isActive: provider.hasActiveFilters,
              activeColor: AppTheme.primaryColor,
              tooltip: "Filter clips by type, tags, or workspaces",
              onTap: () => _showFilterPanel(context, provider),
              isDark: isDark,
            ),
            const SizedBox(width: 4),

            // Pin button
            _buildPinButton(viewProvider, isDark),
            const SizedBox(width: 4),

            // Full screen button
            _buildFullScreenButton(viewProvider, isDark),
            const SizedBox(width: 4),

            // Red banner the moment capture stops recording
            // (rendered as an overlay below — a Row child overflowed the dock)

            // Library menu
            _buildLibraryMenu(context, isDark),
            const SizedBox(width: 4),

            // Settings button
            _buildSettingsButton(context, isDark),
          ],
        ),
          ),
          Positioned(
            right: 6,
            top: 4,
            child: _CaptureHealthDot(service: provider.clipboardService),
          ),
        ],
      );
    }

    // Wide / Bottom Dock Balanced Header Layout
    final searchWidth = (maxWidth * 0.28).clamp(220.0, 320.0);

    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.surfaceDark : AppTheme.surfaceLight,
        border: Border(bottom: BorderSide(color: dividerColor, width: 1)),
      ),
      child: Row(
        children: [
          // 1. Left Section: Filter Pills & Workspace
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildTypeFilterChip(
                    label: "All",
                    filter: ContentTypeFilter.all,
                    current: provider.filterContentType,
                    onTap: () =>
                        provider.setFilterContentType(ContentTypeFilter.all),
                    isDark: isDark,
                  ),
                  const SizedBox(width: 3),
                  _buildTypeFilterChip(
                    label: "Text",
                    filter: ContentTypeFilter.text,
                    current: provider.filterContentType,
                    onTap: () =>
                        provider.setFilterContentType(ContentTypeFilter.text),
                    isDark: isDark,
                  ),
                  const SizedBox(width: 3),
                  _buildTypeFilterChip(
                    label: "Images",
                    filter: ContentTypeFilter.images,
                    current: provider.filterContentType,
                    onTap: () =>
                        provider.setFilterContentType(ContentTypeFilter.images),
                    isDark: isDark,
                  ),
                  const SizedBox(width: 3),
                  _buildTypeFilterChip(
                    label: "URLs",
                    filter: ContentTypeFilter.urls,
                    current: provider.filterContentType,
                    onTap: () =>
                        provider.setFilterContentType(ContentTypeFilter.urls),
                    isDark: isDark,
                  ),
                  const SizedBox(width: 3),
                  _buildTypeFilterChip(
                    label: "Code",
                    filter: ContentTypeFilter.code,
                    current: provider.filterContentType,
                    onTap: () =>
                        provider.setFilterContentType(ContentTypeFilter.code),
                    isDark: isDark,
                  ),
                  const SizedBox(width: 5),
                  Container(
                    height: 12,
                    width: 1,
                    color: dividerColor,
                  ),
                  const SizedBox(width: 5),
                  // Visible indicator for an AI-tag filter started by
                  // clicking a tag chip on a card — otherwise the active
                  // filter is invisible unless you open the filter sheet.
                  if (provider.filterAiTag != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: GestureDetector(
                        onTap: () => provider.setFilterAiTag(null),
                        child: Container(
                          height: 26,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          decoration: BoxDecoration(
                            color: AppTheme.primaryColor.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color:
                                  AppTheme.primaryColor.withValues(alpha: 0.5),
                              width: 0.8,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.sell_outlined,
                                  size: 12, color: AppTheme.primaryColor),
                              const SizedBox(width: 4),
                              Text(
                                provider.filterAiTag!,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.primaryColor,
                                ),
                              ),
                              const SizedBox(width: 4),
                              const Icon(Icons.close,
                                  size: 11, color: AppTheme.primaryColor),
                            ],
                          ),
                        ),
                      ),
                    ),
                  _buildCustomPill(
                    label: "Starred",
                    icon: provider.filterFavorites
                        ? Icons.star_rounded
                        : Icons.star_border_rounded,
                    isActive: provider.filterFavorites,
                    activeColor: Colors.amber,
                    onTap: () =>
                        provider.setFilterFavorites(!provider.filterFavorites),
                    isDark: isDark,
                  ),
                  const SizedBox(width: 3),
                  _buildCustomPill(
                    label: provider.pasteStackMode
                        ? "Stack (${provider.pasteStackCount})"
                        : "Stack",
                    icon: Icons.layers_outlined,
                    isActive: provider.pasteStackMode,
                    activeColor: Colors.orange,
                    tooltip:
                        "Paste stack: queue clips and paste in order (⌘1-9)",
                    onTap: () => provider.togglePasteStackMode(),
                    isDark: isDark,
                  ),
                  const SizedBox(width: 3),
                  Consumer<ViewProvider>(
                    builder: (context, vp, _) {
                      final activeWs = vp.activeWorkspaceId;
                      final isFiltered = provider.filterGroupId != null;
                      return _buildCustomPill(
                        label: activeWs != null
                            ? "Workspace"
                            : (isFiltered ? "Workspace" : "All WS"),
                        icon: Icons.folder_outlined,
                        isActive: activeWs != null || isFiltered,
                        activeColor: AppTheme.accentColor,
                        tooltip: "Filter by workspace / project",
                        onTap: () => _showFilterPanel(context, provider),
                        isDark: isDark,
                      );
                    },
                  ),
                  const SizedBox(width: 3),
                  _buildCustomPill(
                    label: provider.selectionMode
                        ? "Select (${provider.selectedCount})"
                        : "Select",
                    icon: Icons.checklist_rounded,
                    isActive: provider.selectionMode,
                    activeColor: AppTheme.primaryColor,
                    tooltip:
                        "Batch select mode: tag, delete, or organize items",
                    onTap: () => provider.toggleSelectionMode(),
                    isDark: isDark,
                  ),
                  const SizedBox(width: 3),
                  _buildCustomPill(
                    label: "Filter",
                    icon: Icons.filter_list_rounded,
                    isActive: provider.hasActiveFilters,
                    activeColor: AppTheme.primaryColor,
                    tooltip: "Filter by type, tag, or workspace",
                    onTap: () => _showFilterPanel(context, provider),
                    isDark: isDark,
                  ),
                ],
              ),
            ),
          ),

          // 2. Center Section: Sleek Modern Notch Search Input
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: SizedBox(
              width: searchWidth,
              child: _buildSearchNotch(
                provider: provider,
                settings: settings,
                isDark: isDark,
                dividerColor: dividerColor,
              ),
            ),
          ),

          // 3. Right Section: Stats, Shortcuts, and Navigation Controls
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Items Count & Status
              ValueListenableBuilder<int>(
                valueListenable: provider.clipboardService.captureHealth,
                builder: (context, failures, _) => Tooltip(
                  message: failures == 0
                      ? 'Clipboard capture is running'
                      : 'Clipboard capture is failing ($failures consecutive)',
                  child: Container(
                    width: 5.5,
                    height: 5.5,
                    decoration: BoxDecoration(
                      color: failures == 0
                          ? AppTheme.emeraldColor
                          : AppTheme.coralColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Text(
                "${provider.filteredItems.length} items",
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w500,
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(width: 8),

              // Shortcut Keycaps
              _buildKeyCap("↵", "Copy", isDark),
              const SizedBox(width: 5),
              _buildKeyCap("⌘1-9", "Paste", isDark),
              const SizedBox(width: 5),
              _buildKeyCap("ESC", "Hide", isDark),

              // Divider before control icons
              Container(
                height: 14,
                width: 1,
                margin: const EdgeInsets.symmetric(horizontal: 6),
                color: dividerColor,
              ),

              // Red banner the moment capture stops recording
              _CaptureHealthPill(service: provider.clipboardService),

              // Pin Button
              _buildPinButton(viewProvider, isDark),
              const SizedBox(width: 4),

              // Full Screen Button
              _buildFullScreenButton(viewProvider, isDark),
              const SizedBox(width: 4),

              // Library Menu
              _buildLibraryMenu(context, isDark),
              const SizedBox(width: 4),

              // Settings Button
              _buildSettingsButton(context, isDark),
            ],
          ),
        ],
      ),
    );
  }

  // Modern Sleek Search Notch Widget
  Widget _buildSearchNotch({
    required ClipboardProvider provider,
    required SettingsProvider settings,
    required bool isDark,
    required Color dividerColor,
  }) {
    final hasQuery =
        provider.searchQuery != null && provider.searchQuery!.isNotEmpty;

    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.baseDark : AppTheme.cardLight,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: provider.isSemanticSearch
              ? AppTheme.accentColor.withValues(alpha: 0.65)
              : (hasQuery
                  ? AppTheme.primaryColor.withValues(alpha: 0.65)
                  : (isDark ? AppTheme.borderDark : AppTheme.borderLight)),
          width: 1.0,
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.search_rounded,
            size: 14,
            color: provider.isSemanticSearch
                ? AppTheme.accentColor
                : AppTheme.primaryColor.withValues(alpha: 0.9),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: TextField(
              controller: _searchController,
              focusNode: _searchFocusNode,
              autofocus: true,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: isDark ? AppTheme.textBright : AppTheme.textPrimary,
              ),
              decoration: InputDecoration(
                hintText: provider.isSemanticSearch
                    ? "Semantic (${settings.embeddingModel.split("/").last})..."
                    : "Search clipboard...",
                hintStyle: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w400,
                  color: AppTheme.textFaint,
                ),
                border: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 6),
              ),
              onChanged: (val) {
                provider.setSearchQuery(
                  val,
                  embeddingBaseUrl: settings.embeddingBaseUrl,
                  embeddingApiKey: settings.embeddingApiKey,
                  embeddingModel: settings.embeddingModel,
                  rerank: settings.rerankEnabled,
                  rerankEndpoint: settings.rerankEndpoint,
                  rerankModel: settings.rerankModel,
                  rerankApiKey: settings.rerankApiKey,
                );
              },
            ),
          ),

          // Semantic / Vector search toggle button
          Tooltip(
            message: provider.isSemanticSearch
                ? "Semantic search active (${settings.embeddingModel}) - Click to use plain text search"
                : "Enable Semantic Vector Search (BGE-M3 / OpenAI)",
            child: InkWell(
              borderRadius: BorderRadius.circular(4),
              onTap: () {
                provider.toggleSemanticSearch(
                  embeddingBaseUrl: settings.embeddingBaseUrl,
                  embeddingApiKey: settings.embeddingApiKey,
                  embeddingModel: settings.embeddingModel,
                  rerank: settings.rerankEnabled,
                  rerankEndpoint: settings.rerankEndpoint,
                  rerankModel: settings.rerankModel,
                  rerankApiKey: settings.rerankApiKey,
                );
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
                child: provider.isSearchingSemantic
                    ? const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 1.5),
                      )
                    : Icon(
                        Icons.auto_awesome,
                        size: 13,
                        color: provider.isSemanticSearch
                            ? AppTheme.accentColor
                            : AppTheme.textFaint,
                      ),
              ),
            ),
          ),

          // Clear button
          if (_searchController.text.isNotEmpty)
            GestureDetector(
              onTap: () {
                _searchController.clear();
                provider.setSearchQuery(
                  "",
                  embeddingBaseUrl: settings.embeddingBaseUrl,
                  embeddingApiKey: settings.embeddingApiKey,
                  embeddingModel: settings.embeddingModel,
                );
              },
              child: const Padding(
                padding: EdgeInsets.only(left: 2, right: 2),
                child: Icon(
                  Icons.clear_rounded,
                  size: 13,
                  color: AppTheme.textSecondary,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPinButton(ViewProvider viewProvider, bool isDark) {
    final isPinned = viewProvider.isPinned;
    return Tooltip(
      message: isPinned ? "Unpin" : "Pin to desktop",
      child: InkWell(
        onTap: () => viewProvider.togglePin(),
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: isPinned
                ? AppTheme.primaryColor.withValues(alpha: 0.22)
                : (isDark
                    ? AppTheme.surfaceElevatedDark
                    : AppTheme.borderLight),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: isPinned
                  ? AppTheme.primaryColor.withValues(alpha: 0.5)
                  : (isDark ? AppTheme.borderDark : AppTheme.borderLight),
              width: 0.8,
            ),
          ),
          child: Center(
            child: Icon(
              isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
              size: 13.5,
              color: isPinned ? AppTheme.primaryColor : AppTheme.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFullScreenButton(ViewProvider viewProvider, bool isDark) {
    final isFullScreen = viewProvider.isFullScreen;
    return Tooltip(
      message: isFullScreen ? "Exit Full Screen" : "Full Screen Mode",
      child: InkWell(
        onTap: () => _toggleFullScreen(viewProvider),
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: isFullScreen
                ? AppTheme.primaryColor.withValues(alpha: 0.22)
                : (isDark
                    ? AppTheme.surfaceElevatedDark
                    : AppTheme.borderLight),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: isFullScreen
                  ? AppTheme.primaryColor.withValues(alpha: 0.5)
                  : (isDark ? AppTheme.borderDark : AppTheme.borderLight),
              width: 0.8,
            ),
          ),
          child: Center(
            child: Icon(
              isFullScreen
                  ? Icons.fullscreen_exit_rounded
                  : Icons.fullscreen_rounded,
              size: 15,
              color:
                  isFullScreen ? AppTheme.primaryColor : AppTheme.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLibraryMenu(BuildContext context, bool isDark) {
    // Optional: the settings/secondary trees do not register TodoProvider.
    // A missing provider must degrade to "no badge", never throw in build.
    final openTodos = context.watch<TodoProvider?>()?.openCount ?? 0;
    return PopupMenuButton<String>(
      tooltip: "Library: tags, snippets, todos and statistics",
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 160),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      itemBuilder: (_) => [
        const PopupMenuItem<String>(
          value: "tags",
          height: 36,
          child: Row(children: [
            Icon(Icons.label_outline, size: 15),
            SizedBox(width: 8),
            Text("Tags", style: TextStyle(fontSize: 12.5)),
          ]),
        ),
        const PopupMenuItem<String>(
          value: "snippets",
          height: 36,
          child: Row(children: [
            Icon(Icons.bookmark_outline, size: 15),
            SizedBox(width: 8),
            Text("Snippets", style: TextStyle(fontSize: 12.5)),
          ]),
        ),
        PopupMenuItem<String>(
          value: "todos",
          height: 36,
          child: Row(children: [
            const Icon(Icons.checklist_rtl, size: 15),
            const SizedBox(width: 8),
            const Text("Todos", style: TextStyle(fontSize: 12.5)),
            if (openTodos > 0) ...[
              const SizedBox(width: 6),
              Text(
                '$openTodos',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.primaryColor,
                ),
              ),
            ],
          ]),
        ),
        const PopupMenuItem<String>(
          value: "statistics",
          height: 36,
          child: Row(children: [
            Icon(Icons.bar_chart, size: 15),
            SizedBox(width: 8),
            Text("Statistics", style: TextStyle(fontSize: 12.5)),
          ]),
        ),
        const PopupMenuItem<String>(
          value: "cleanup",
          height: 36,
          child: Row(children: [
            Icon(Icons.auto_fix_high_rounded,
                size: 15, color: AppTheme.primaryColor),
            SizedBox(width: 8),
            Text("Clean & Cluster", style: TextStyle(fontSize: 12.5)),
          ]),
        ),
        const PopupMenuItem<String>(
          value: "workspaces",
          height: 36,
          child: Row(children: [
            Icon(Icons.workspaces_outlined, size: 15),
            SizedBox(width: 8),
            Text("Workspaces", style: TextStyle(fontSize: 12.5)),
          ]),
        ),
        const PopupMenuDivider(height: 8),
        const PopupMenuItem<String>(
          value: "smart",
          height: 36,
          child: Row(children: [
            Icon(Icons.smart_toy_outlined,
                size: 15, color: AppTheme.primaryColor),
            SizedBox(width: 8),
            Text("Smart Command", style: TextStyle(fontSize: 12.5)),
          ]),
        ),
      ],
      onSelected: (value) {
        switch (value) {
          case "workspaces":
            _showWorkspacePicker(
              context,
              context.read<ViewProvider>(),
              context.read<ClipboardProvider>(),
            );
            break;
          case "tags":
            _pushScreen(context, const TagsScreen());
            break;
          case "snippets":
            _pushScreen(context, const SnippetsScreen());
            break;
          case "todos":
            _pushScreen(context, const TodosScreen());
            break;
          case "statistics":
            _pushScreen(context, const StatisticsScreen());
            break;
          case "cleanup":
            HistoryCleanupWizard.show(context);
            break;
          case "smart":
            SmartCommandBar.show(context);
            break;
        }
      },
      child: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          color: isDark ? AppTheme.surfaceElevatedDark : AppTheme.borderLight,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
            width: 0.8,
          ),
        ),
        child: const Center(
          child: Icon(
            Icons.library_books_outlined,
            size: 13.5,
            color: AppTheme.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildSettingsButton(BuildContext context, bool isDark) {
    return Tooltip(
      message: "Preferences (⌘,)",
      child: InkWell(
        onTap: () => _openSettings(context),
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: isDark ? AppTheme.surfaceElevatedDark : AppTheme.borderLight,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
              width: 0.8,
            ),
          ),
          child: const Center(
            child: Icon(
              Icons.settings_outlined,
              size: 13.5,
              color: AppTheme.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTypeFilterChip({
    required String label,
    required ContentTypeFilter filter,
    required ContentTypeFilter current,
    required VoidCallback onTap,
    required bool isDark,
  }) {
    final isSelected = filter == current;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isSelected
              ? AppTheme.primaryColor.withValues(alpha: 0.20)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: isSelected
                ? AppTheme.primaryColor.withValues(alpha: 0.45)
                : (isDark ? AppTheme.borderDark : AppTheme.borderLight),
            width: 0.8,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
            color: isSelected ? AppTheme.textBright : AppTheme.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildCustomPill({
    required String label,
    required IconData icon,
    required bool isActive,
    required Color activeColor,
    required VoidCallback onTap,
    required bool isDark,
    String? tooltip,
  }) {
    final pill = GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: isActive
              ? activeColor.withValues(alpha: 0.18)
              : (isDark ? AppTheme.surfaceElevatedDark : AppTheme.borderLight),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: isActive
                ? activeColor.withValues(alpha: 0.5)
                : (isDark ? AppTheme.borderDark : AppTheme.borderLight),
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 13,
              color: isActive ? activeColor : AppTheme.textSecondary,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
                color: isActive ? AppTheme.textBright : AppTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
    final message = tooltip;
    return message == null ? pill : Tooltip(message: message, child: pill);
  }

  // ── Batch Action Bar ──
  Widget _buildBatchActionBar(BuildContext context) {
    return Consumer<ClipboardProvider>(
      builder: (context, provider, _) {
        if (!provider.selectionMode) {
          return const SizedBox.shrink();
        }

        final isDark = Theme.of(context).brightness == Brightness.dark;

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color:
                AppTheme.primaryColor.withValues(alpha: isDark ? 0.14 : 0.08),
            border: Border(
              bottom: BorderSide(
                color: AppTheme.primaryColor.withValues(alpha: 0.25),
                width: 1,
              ),
            ),
          ),
          // The bar can be on screen in a narrow side dock (dock resized while
          // a selection is active), where the four labelled actions plus the
          // Select All text do not fit. Wide docks keep the original
          // left-label / right-actions layout with a Spacer; narrow ones scroll
          // so every action stays reachable instead of overflowing.
          child: LayoutBuilder(
            builder: (context, constraints) {
              final leading = [
                GestureDetector(
                  onTap: () => provider.toggleSelectAll(),
                  child: Text(
                    provider.allSelected ? 'Deselect All' : 'Select All',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.primaryColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Text(
                  provider.selectedCount == 0
                      ? 'Tap cards to select items'
                      : '${provider.selectedCount} selected',
                  style: TextStyle(
                    fontSize: 12,
                    fontStyle: provider.selectedCount == 0
                        ? FontStyle.italic
                        : FontStyle.normal,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ];
              final actions = <Widget>[
                _BatchActionButton(
                  icon: Icons.label_outline,
                  label: 'Tag',
                  color: AppTheme.primaryColor,
                  enabled: provider.selectedCount > 0,
                  onPressed: () => _showBatchTagDialog(context, provider),
                ),
                const SizedBox(width: 8),
                _BatchActionButton(
                  icon: Icons.folder_outlined,
                  label: 'Group',
                  color: AppTheme.accentColor,
                  enabled: provider.selectedCount > 0,
                  onPressed: () => _showBatchGroupDialog(context, provider),
                ),
                const SizedBox(width: 8),
                _BatchActionButton(
                  icon: Icons.checklist_rtl,
                  label: 'TODO',
                  color: AppTheme.emeraldColor,
                  enabled: provider.selectedCount > 0,
                  onPressed: () => _batchAddToTodo(context, provider),
                ),
                const SizedBox(width: 8),
                _BatchActionButton(
                  icon: Icons.delete_outline,
                  label: 'Delete',
                  color: AppTheme.coralColor,
                  enabled: provider.selectedCount > 0,
                  onPressed: () => _confirmBatchDelete(context, provider),
                ),
                const SizedBox(width: 8),
                IconButton(
                  icon: const Icon(Icons.close, size: 16),
                  tooltip: 'Exit Selection',
                  onPressed: () => provider.toggleSelectionMode(),
                ),
              ];

              if (constraints.maxWidth < 700) {
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [...leading, ...actions]),
                );
              }
              return Row(
                children: [...leading, const Spacer(), ...actions],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildKeyCap(String key, String action, bool isDark) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
          decoration: BoxDecoration(
            color: isDark ? AppTheme.surfaceElevatedDark : AppTheme.baseLight,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(
              color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
              width: 0.8,
            ),
          ),
          child: Text(
            key,
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w600,
              fontFamily: 'monospace',
              color: AppTheme.textPrimary,
            ),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          action,
          style: const TextStyle(
            fontSize: 10,
            color: AppTheme.textSecondary,
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState(bool isDark, ClipboardProvider provider) {
    final query = provider.searchQuery ?? '';
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.content_paste_off_rounded,
            size: 48,
            color: AppTheme.iconMutedDark,
          ),
          const SizedBox(height: 12),
          Text(
            query.isNotEmpty
                ? 'No clips match "$query"'
                : 'No clipboard history yet',
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Copy text, code, or images anywhere to see them here',
            style: TextStyle(
              fontSize: 12,
              color: AppTheme.textFaint,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchPageState(ClipboardProvider provider) {
    final loading = provider.isLoadingMore;
    final query = provider.searchQuery ?? '';
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.search_off_rounded,
            size: 42,
            color: AppTheme.iconMutedDark,
          ),
          const SizedBox(height: 10),
          Text(
            loading
                ? 'Searching more clipboard history…'
                : 'No matches for "$query" in this page',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Older clipboard pages may still contain matches.',
            style: TextStyle(fontSize: 12, color: AppTheme.textFaint),
          ),
          const SizedBox(height: 8),
          loading
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : OutlinedButton.icon(
                  onPressed: provider.loadMore,
                  icon: const Icon(Icons.history_rounded, size: 16),
                  label: const Text('Search older clips'),
                ),
        ],
      ),
    );
  }

  // ── Workspace Picker Dialog ──
  void _showWorkspacePicker(
    BuildContext context,
    ViewProvider vp,
    ClipboardProvider provider,
  ) {
    final groups = provider.groups;
    final activeId = vp.activeWorkspaceId;

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.workspaces_outlined, size: 20),
              SizedBox(width: 8),
              Text('Select Workspace'),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.all_inclusive),
                title: const Text('All Workspaces (No filter)'),
                selected: activeId == null,
                trailing: activeId == null
                    ? const Icon(Icons.check, color: AppTheme.primaryColor)
                    : null,
                onTap: () {
                  vp.setActiveWorkspace(null);
                  _syncWorkspace(vp, provider);
                  Navigator.pop(context);
                },
              ),
              const Divider(),
              if (groups.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(8.0),
                  child: Text(
                    'No workspaces configured yet. Create one in Settings.',
                    style:
                        TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                  ),
                ),
              ...groups.map((g) {
                final isSel = g.id == activeId;
                return ListTile(
                  leading: Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: _parseColor(g.color),
                      shape: BoxShape.circle,
                    ),
                  ),
                  title: Text(g.name),
                  selected: isSel,
                  trailing: isSel
                      ? const Icon(Icons.check, color: AppTheme.primaryColor)
                      : null,
                  onTap: () {
                    vp.setActiveWorkspace(g.id);
                    _syncWorkspace(vp, provider);
                    Navigator.pop(context);
                  },
                );
              }),
            ],
          ),
        );
      },
    );
  }

  Color _parseColor(String hex) {
    try {
      return Color(int.parse(hex.replaceFirst('#', '0xFF')));
    } catch (_) {
      return Colors.blue;
    }
  }

  void _showFilterPanel(BuildContext context, ClipboardProvider provider) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const ClipboardFilterPanel(),
    );
  }

  void _showBatchTagDialog(BuildContext context, ClipboardProvider provider) {
    final tags = provider.tags;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Tag to Selected'),
        content: SizedBox(
          width: 300,
          child: tags.isEmpty
              ? const Text('No tags available. Create tags in Settings.')
              : ListView(
                  shrinkWrap: true,
                  children: tags.map((t) {
                    return ListTile(
                      leading: const Icon(Icons.label, size: 16),
                      title: Text(t.name),
                      onTap: () async {
                        await provider.batchSetTag(t.id, t.name);
                        if (ctx.mounted) Navigator.pop(ctx);
                      },
                    );
                  }).toList(),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }

  void _showBatchGroupDialog(BuildContext context, ClipboardProvider provider) {
    final groups = provider.groups;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Assign Group to Selected'),
        content: SizedBox(
          width: 300,
          child: ListView(
            shrinkWrap: true,
            children: groups.map((g) {
              return ListTile(
                leading: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: _parseColor(g.color),
                    shape: BoxShape.circle,
                  ),
                ),
                title: Text(g.name),
                onTap: () async {
                  await provider.batchAssignGroup(g.id);
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              );
            }).toList(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }

  void _confirmBatchDelete(BuildContext context, ClipboardProvider provider) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Selected Clips?'),
        content: Text(
          'Are you sure you want to delete ${provider.selectedCount} clips?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              await provider.batchDelete();
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  /// Turns every selected clip into a TODO task (content snapshot + back
  /// pointer). Textless clips (images without OCR) are skipped and reported,
  /// because a task with an empty snapshot is useless.
  Future<void> _batchAddToTodo(
    BuildContext context,
    ClipboardProvider provider,
  ) async {
    final todos = context.read<TodoProvider?>();
    if (todos == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('TODO list unavailable in this window')),
      );
      return;
    }
    final selected = provider.items
        .where((i) => provider.selectedIds.contains(i.id))
        .toList();
    var added = 0;
    var skipped = 0;
    for (final item in selected) {
      final title = TodoItem.titleFromContent(item.displayContent);
      if (title.isEmpty) {
        skipped++;
        continue;
      }
      await todos.addTodo(
        title: title,
        content: item.displayContent,
        clipId: item.id,
      );
      added++;
    }
    if (!context.mounted) return;
    provider.toggleSelectionMode();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Added $added to TODO'
          '${skipped > 0 ? ' ($skipped skipped — no text)' : ''}',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }
}

class _BatchActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onPressed;
  final bool enabled;

  const _BatchActionButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onPressed,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return ElevatedButton.icon(
      icon: Icon(icon, size: 14, color: enabled ? color : AppTheme.textFaint),
      label: Text(
        label,
        style: TextStyle(
            fontSize: 11,
            color: enabled ? color : AppTheme.textFaint,
            fontWeight: FontWeight.w600),
      ),
      style: ElevatedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        backgroundColor:
            (enabled ? color : AppTheme.textFaint).withValues(alpha: 0.12),
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
      onPressed: enabled ? onPressed : null,
    );
  }
}

/// Red, unmissable "CAPTURE DOWN" pill. Hidden while capture is healthy, so it
/// adds no noise to the header; it appears the moment the watcher starts
/// failing. This is the fallback signal when notification permission is denied.
class _CaptureHealthPill extends StatelessWidget {
  const _CaptureHealthPill({required this.service});

  final ClipboardService service;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: service.captureHealth,
      builder: (context, failures, _) {
        if (failures == 0) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Tooltip(
            message: 'Clipboard capture is failing ($failures consecutive). '
                'Click to open Diagnostics → Logs.',
            child: InkWell(
              onTap: () => DiagnosticsBar.open(context, tab: 2),
              borderRadius: BorderRadius.circular(6),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: AppTheme.coralColor.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: AppTheme.coralColor.withValues(alpha: 0.55),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.warning_amber_rounded,
                        size: 12, color: AppTheme.coralColor),
                    const SizedBox(width: 4),
                    Text(
                      'CAPTURE DOWN · $failures',
                      style: const TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.3,
                        color: AppTheme.coralColor,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Zero-layout-cost capture-health indicator for the narrow side dock. A Row
/// child (even icon-only) overflowed the 420 px wide header, so this is drawn
/// as an overlay instead.
class _CaptureHealthDot extends StatelessWidget {
  const _CaptureHealthDot({required this.service});

  final ClipboardService service;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: service.captureHealth,
      builder: (context, failures, _) {
        if (failures == 0) return const SizedBox.shrink();
        return Tooltip(
          message: 'Clipboard capture is failing ($failures consecutive). '
              'Tap to open Diagnostics → Logs.',
          child: GestureDetector(
            onTap: () => DiagnosticsBar.open(context, tab: 2),
            child: Container(
              width: 9,
              height: 9,
              decoration: const BoxDecoration(
                color: AppTheme.coralColor,
                shape: BoxShape.circle,
              ),
            ),
          ),
        );
      },
    );
  }
}
