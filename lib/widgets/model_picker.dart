import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/settings_provider.dart';
import '../services/ai_endpoint_service.dart';
import '../utils/theme.dart';

/// Compact capability badges (Text / Vision / Audio / ...).
class CapabilityChips extends StatelessWidget {
  const CapabilityChips({
    super.key,
    required this.capabilities,
    this.dense = false,
    this.max = 5,
  });

  final List<String> capabilities;
  final bool dense;
  final int max;

  static const _icons = <String, IconData>{
    'text': Icons.notes_rounded,
    'vision': Icons.visibility_rounded,
    'audio': Icons.graphic_eq_rounded,
    'video': Icons.videocam_rounded,
    'image_gen': Icons.image_rounded,
    'embedding': Icons.scatter_plot_rounded,
    'reasoning': Icons.psychology_rounded,
    'tools': Icons.handyman_rounded,
  };

  static const _labels = <String, String>{
    'text': 'Text',
    'vision': 'Vision',
    'audio': 'Audio',
    'video': 'Video',
    'image_gen': 'Image',
    'embedding': 'Embed',
    'reasoning': 'Reasoning',
    'tools': 'Tools',
  };

  @override
  Widget build(BuildContext context) {
    if (capabilities.isEmpty) return const SizedBox.shrink();
    final shown = capabilities.take(max).toList();
    final extra = capabilities.length - shown.length;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final cap in shown)
          Padding(
            padding: EdgeInsets.only(right: dense ? 3 : 4),
            child: Tooltip(
              message: _labels[cap] ?? cap,
              child: Container(
                padding: EdgeInsets.symmetric(
                    horizontal: dense ? 3 : 5, vertical: 1),
                decoration: BoxDecoration(
                  color: AppTheme.primaryColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Icon(
                  _icons[cap] ?? Icons.help_outline_rounded,
                  size: dense ? 9 : 11,
                  color: AppTheme.primaryColor,
                ),
              ),
            ),
          ),
        if (extra > 0)
          Text(
            '+$extra',
            style: const TextStyle(
                fontSize: 9, color: AppTheme.textSecondary),
          ),
      ],
    );
  }
}

/// Opens the searchable, virtualized model picker.
///
/// Returns the selected model id, or null when cancelled. With gateways that
/// expose thousands of models (goflow), the old dropdown built every item up
/// front and froze the pane — this picker lazily builds only visible rows.
Future<String?> showModelPicker(
  BuildContext context, {
  String? current,
  String title = 'Select AI Model',
  bool allowClear = false,
}) {
  return showDialog<String>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _ModelPickerDialog(
      current: current,
      title: title,
      allowClear: allowClear,
    ),
  );
}

enum _RowKind { header, model }

class _Row {
  const _Row.header(this.title, {this.count = 0})
      : kind = _RowKind.header,
        modelId = null,
        selected = false;
  const _Row.model(this.modelId, {this.selected = false})
      : kind = _RowKind.model,
        title = null,
        count = 0;

  final _RowKind kind;
  final String? title;
  final String? modelId;
  final bool selected;
  final int count;
}

class _ModelPickerDialog extends StatefulWidget {
  const _ModelPickerDialog({
    required this.current,
    required this.title,
    required this.allowClear,
  });

  final String? current;
  final String title;
  final bool allowClear;

  @override
  State<_ModelPickerDialog> createState() => _ModelPickerDialogState();
}

class _ModelPickerDialogState extends State<_ModelPickerDialog> {
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();

  String _query = '';
  final Map<String, ModelTestResult> _testResults = {};
  final Set<String> _testing = {};
  bool _showTestedOnly = false;

  SettingsProvider get _settings => context.read<SettingsProvider>();

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      if (mounted) setState(() => _query = _searchController.text);
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  List<String> get _allIds => _settings.allAvailableModelIds;

  List<_Row> _buildRows() {
    final query = _query.trim().toLowerCase();
    final settings = _settings;

    bool matches(String id) =>
        query.isEmpty || id.toLowerCase().contains(query);

    var ids = _allIds.where(matches).toList();

    if (_showTestedOnly) {
      ids = ids.where(_testResults.containsKey).toList();
    }

    final favorites =
        settings.favoriteModels.where(ids.contains).toList();
    final recents = settings.recentModels
        .where((m) => ids.contains(m) && !favorites.contains(m))
        .toList();
    final rest = ids
        .where((m) => !favorites.contains(m) && !recents.contains(m))
        .toList()
      ..sort();

    final rows = <_Row>[];
    if (favorites.isNotEmpty) {
      rows.add(_Row.header('Favorites', count: favorites.length));
      rows.addAll(favorites.map((m) => _Row.model(m,
          selected: m == widget.current)));
    }
    if (recents.isNotEmpty) {
      rows.add(_Row.header('Recently used', count: recents.length));
      rows.addAll(recents
          .map((m) => _Row.model(m, selected: m == widget.current)));
    }
    if (rest.isNotEmpty) {
      rows.add(_Row.header('All models', count: rest.length));
      rows.addAll(
          rest.map((m) => _Row.model(m, selected: m == widget.current)));
    }
    return rows;
  }

  Future<void> _test(String modelId) async {
    final settings = _settings;
    setState(() {
      _testing.add(modelId);
      _testResults.remove(modelId);
    });
    final result = await AiEndpointService.instance.testModel(
      baseUrl: settings.effectiveBaseUrl,
      apiKey: settings.aiApiKey,
      model: modelId,
    );
    if (!mounted) return;
    setState(() {
      _testing.remove(modelId);
      _testResults[modelId] = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final rows = _buildRows();
    final total = _allIds.length;
    final shownCount = rows.where((r) => r.kind == _RowKind.model).length;

    return Dialog(
      alignment: Alignment.center,
      insetPadding: const EdgeInsets.all(40),
      backgroundColor: isDark ? AppTheme.baseDark : AppTheme.surfaceLight,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: SizedBox(
        width: 660,
        height: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── Header ──
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
              child: Row(
                children: [
                  const Icon(Icons.model_training_rounded,
                      size: 16, color: AppTheme.primaryColor),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      widget.title,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      [
                        '$total available',
                        if (shownCount != total) '$shownCount shown',
                        settings.aiProvider,
                      ].join(' · '),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 11, color: AppTheme.textSecondary),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Fetch models from the endpoint',
                    iconSize: 17,
                    onPressed: settings.isFetchingModels
                        ? null
                        : () => settings.fetchModelsForCurrentEndpoint(),
                    icon: settings.isFetchingModels
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.refresh_rounded),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    iconSize: 18,
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),

            // ── Search ──
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                controller: _searchController,
                autofocus: true,
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'Search $total models…',
                  isDense: true,
                  prefixIcon: const Icon(Icons.search_rounded, size: 17),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 15),
                          onPressed: _searchController.clear,
                        ),
                  border: const OutlineInputBorder(),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 9),
                ),
              ),
            ),

            // ── Fetch status (success OR failure is always visible) ──
            if (settings.isFetchingModels)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: LinearProgressIndicator(minHeight: 2),
              ),
            if (settings.fetchModelsError != null)
              _StatusBanner(
                success: false,
                message: 'Model fetch failed',
                details: settings.fetchModelsError!,
                onDismiss: settings.clearFetchModelsStatus,
              )
            else if (settings.fetchModelsInfo != null)
              _StatusBanner(
                success: true,
                message: settings.fetchModelsInfo!,
                onDismiss: settings.clearFetchModelsStatus,
              ),

            // ── Quick filters ──
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Row(
                children: [
                  FilterChip(
                    label: const Text('Tested only',
                        style: TextStyle(fontSize: 11)),
                    selected: _showTestedOnly,
                    onSelected: (v) =>
                        setState(() => _showTestedOnly = v),
                    visualDensity: VisualDensity.compact,
                  ),
                  const SizedBox(width: 8),
                  if (widget.allowClear)
                    ActionChip(
                      label: const Text('Clear selection',
                          style: TextStyle(fontSize: 11)),
                      onPressed: () => Navigator.of(context).pop(''),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ),

            const Divider(height: 1),

            // ── Model list (lazy) ──
            Expanded(
              child: rows.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            total == 0
                                ? 'No models loaded yet.'
                                : 'No model matches "$_query".',
                            style: const TextStyle(
                                fontSize: 12.5,
                                color: AppTheme.textSecondary),
                          ),
                          const SizedBox(height: 12),
                          if (total == 0)
                            ElevatedButton.icon(
                              onPressed: settings.isFetchingModels
                                  ? null
                                  : () =>
                                      settings.fetchModelsForCurrentEndpoint(),
                              icon: const Icon(Icons.download_rounded,
                                  size: 15),
                              label: const Text('Fetch models'),
                            ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      itemCount: rows.length,
                      // Large lists: keep a fixed extent so scrolling thousands
                      // of rows stays at 60fps.
                      itemExtent: null,
                      itemBuilder: (context, index) {
                        final row = rows[index];
                        if (row.kind == _RowKind.header) {
                          return _SectionHeader(
                              title: row.title!, count: row.count);
                        }
                        return _ModelRow(
                          modelId: row.modelId!,
                          selected: row.selected,
                          capabilities:
                              settings.capabilitiesFor(row.modelId!),
                          favorite:
                              settings.isFavoriteModel(row.modelId!),
                          testing: _testing.contains(row.modelId!),
                          testResult: _testResults[row.modelId],
                          onTap: () =>
                              Navigator.of(context).pop(row.modelId),
                          onFavorite: () =>
                              settings.toggleFavoriteModel(row.modelId!),
                          onTest: () => _test(row.modelId!),
                        );
                      },
                    ),
            ),

            // ── Footer ──
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Endpoint: ${settings.effectiveBaseUrl}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 10.5,
                          fontFamily: 'monospace',
                          color: AppTheme.textSecondary),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    child: const Text('Close',
                        style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.count});
  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: Row(
        children: [
          Text(
            title.toUpperCase(),
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: AppTheme.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _ModelRow extends StatelessWidget {
  const _ModelRow({
    required this.modelId,
    required this.selected,
    required this.capabilities,
    required this.favorite,
    required this.testing,
    required this.testResult,
    required this.onTap,
    required this.onFavorite,
    required this.onTest,
  });

  final String modelId;
  final bool selected;
  final List<String> capabilities;
  final bool favorite;
  final bool testing;
  final ModelTestResult? testResult;
  final VoidCallback onTap;
  final VoidCallback onFavorite;
  final VoidCallback onTest;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final result = testResult;

    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.primaryColor.withValues(alpha: 0.10)
              : Colors.transparent,
          border: Border(
            bottom: BorderSide(
              color: isDark
                  ? AppTheme.borderDark.withValues(alpha: 0.5)
                  : AppTheme.borderLight.withValues(alpha: 0.7),
            ),
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.circle_outlined,
              size: 14,
              color: selected
                  ? AppTheme.primaryColor
                  : AppTheme.textSecondary.withValues(alpha: 0.5),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                modelId,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontFamily: 'monospace',
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                  color: selected
                      ? AppTheme.primaryColor
                      : (isDark
                          ? AppTheme.textBright
                          : AppTheme.textPrimary),
                ),
              ),
            ),
            const SizedBox(width: 8),
            CapabilityChips(capabilities: capabilities, dense: true),
            const SizedBox(width: 6),
            _TestButton(
              testing: testing,
              result: result,
              onTap: onTest,
            ),
            IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
              tooltip: favorite
                  ? 'Remove from favorites'
                  : 'Add to favorites',
              iconSize: 15,
              onPressed: onFavorite,
              icon: Icon(
                favorite ? Icons.star_rounded : Icons.star_border_rounded,
                color: favorite
                    ? const Color(0xFFF0A93B)
                    : AppTheme.textSecondary.withValues(alpha: 0.6),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TestButton extends StatelessWidget {
  const _TestButton({
    required this.testing,
    required this.result,
    required this.onTap,
  });

  final bool testing;
  final ModelTestResult? result;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (testing) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 6),
        child: SizedBox(
          width: 12,
          height: 12,
          child: CircularProgressIndicator(strokeWidth: 1.6),
        ),
      );
    }

    if (result != null) {
      final ok = result!.ok;
      return Tooltip(
        message: ok
            ? '${result!.message}\n${result!.details}'
            : '${result!.message}\n${result!.details}',
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(4),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Icon(
              ok ? Icons.check_circle_rounded : Icons.error_rounded,
              size: 14,
              color: ok ? Colors.green : Colors.redAccent,
            ),
          ),
        ),
      );
    }

    return IconButton(
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
      tooltip: 'Test this model (one-shot completion)',
      iconSize: 15,
      onPressed: onTap,
      icon: Icon(
        Icons.bolt_rounded,
        color: AppTheme.textSecondary.withValues(alpha: 0.6),
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({
    required this.success,
    required this.message,
    this.details,
    this.onDismiss,
  });

  final bool success;
  final String message;
  final String? details;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final color = success ? Colors.green : Colors.redAccent;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.fromLTRB(10, 7, 6, 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                success
                    ? Icons.check_circle_outline_rounded
                    : Icons.error_outline_rounded,
                size: 14,
                color: color,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: success ? Colors.green.shade400 : color,
                  ),
                ),
              ),
              if (onDismiss != null)
                InkWell(
                  onTap: onDismiss,
                  child: const Icon(Icons.close_rounded,
                      size: 13, color: AppTheme.textSecondary),
                ),
            ],
          ),
          if (details != null && details!.isNotEmpty) ...[
            const SizedBox(height: 4),
            SelectableText(
              details!,
              style: const TextStyle(
                fontSize: 10.5,
                fontFamily: 'monospace',
                height: 1.35,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Read-only model field that opens [showModelPicker].
///
/// Replaces the old dropdowns: with thousands of models a `DropdownButton`
/// built every item up front and froze the pane, while this field renders a
/// single row and delegates to the virtualized picker.
class ModelPickerField extends StatefulWidget {
  const ModelPickerField({
    super.key,
    required this.settings,
    required this.value,
    required this.onChanged,
    this.hint = 'Select a model',
    this.allowClear = false,
    this.showTest = true,
  });

  final SettingsProvider settings;
  final String value;
  final ValueChanged<String> onChanged;
  final String hint;
  final bool allowClear;
  final bool showTest;

  @override
  State<ModelPickerField> createState() => _ModelPickerFieldState();
}

class _ModelPickerFieldState extends State<ModelPickerField> {
  bool _testing = false;
  ModelTestResult? _result;

  SettingsProvider get _settings => widget.settings;

  Future<void> _pick() async {
    final picked = await showModelPicker(
      context,
      current: widget.value.isEmpty ? null : widget.value,
      allowClear: widget.allowClear,
    );
    if (picked == null || !mounted) return;
    widget.onChanged(picked);
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _result = null;
    });
    final result = await AiEndpointService.instance.testModel(
      baseUrl: _settings.effectiveBaseUrl,
      apiKey: _settings.aiApiKey,
      model: widget.value,
    );
    if (!mounted) return;
    setState(() {
      _testing = false;
      _result = result;
    });
    // Surface failures in the pane as well as in the icon tooltip.
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(
      content: Text(result.ok ? result.message : '${result.message} — ${result.details}'),
      backgroundColor: result.ok ? Colors.green : Colors.red,
      duration: Duration(seconds: result.ok ? 2 : 6),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasValue = widget.value.isNotEmpty;
    final caps = hasValue ? _settings.capabilitiesFor(widget.value) : const <String>[];
    final favorite = hasValue && _settings.isFavoriteModel(widget.value);
    final result = _result;

    return Material(
      color: isDark
          ? AppTheme.surfaceElevatedDark.withValues(alpha: 0.6)
          : AppTheme.cardLight,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: _pick,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
            ),
          ),
          child: Row(
            children: [
              const Icon(Icons.model_training_rounded,
                  size: 14, color: AppTheme.primaryColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  hasValue ? widget.value : widget.hint,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontFamily: hasValue ? 'monospace' : null,
                    color: hasValue
                        ? (isDark ? AppTheme.textBright : AppTheme.textPrimary)
                        : AppTheme.textSecondary,
                  ),
                ),
              ),
              if (hasValue) ...[
                CapabilityChips(capabilities: caps, dense: true),
                const SizedBox(width: 6),
              ],
              if (hasValue && widget.showTest)
                _testing
                    ? const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 5),
                        child: SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 1.6),
                        ),
                      )
                    : IconButton(
                        padding: EdgeInsets.zero,
                        constraints:
                            const BoxConstraints(minWidth: 26, minHeight: 26),
                        tooltip: result == null
                            ? 'Test this model'
                            : (result.ok
                                ? result.message
                                : '${result.message}\n${result.details}'),
                        iconSize: 15,
                        onPressed: _test,
                        icon: Icon(
                          result == null
                              ? Icons.bolt_rounded
                              : (result.ok
                                  ? Icons.check_circle_rounded
                                  : Icons.error_rounded),
                          color: result == null
                              ? AppTheme.textSecondary
                              : (result.ok ? Colors.green : Colors.redAccent),
                        ),
                      ),
              if (hasValue)
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 26, minHeight: 26),
                  tooltip: favorite
                      ? 'Remove from favorites'
                      : 'Add to favorites',
                  iconSize: 15,
                  onPressed: () => _settings.toggleFavoriteModel(widget.value),
                  icon: Icon(
                    favorite ? Icons.star_rounded : Icons.star_border_rounded,
                    color: favorite
                        ? const Color(0xFFF0A93B)
                        : AppTheme.textSecondary.withValues(alpha: 0.6),
                  ),
                ),
              const SizedBox(width: 2),
              const Icon(Icons.unfold_more_rounded,
                  size: 14, color: AppTheme.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}
