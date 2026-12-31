import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../providers/clipboard_provider.dart';
import '../services/diagnostics_service.dart';
import '../services/notification_service.dart';
import '../services/statistics_service.dart';
import '../utils/content_type_detector.dart';
import '../utils/theme.dart';

/// Bottom-left diagnostics launcher (Stats / Network / Logs).
///
/// Sits as an overlay so it never steals layout space from the dock grid or
/// the settings panes. Tapping a tab opens the matching diagnostics tab in a
/// bottom-anchored panel.
class DiagnosticsBar extends StatefulWidget {
  const DiagnosticsBar({super.key, this.initialTab = 0});

  /// 0 = Stats, 1 = Network, 2 = Logs.
  final int initialTab;

  /// Opens the panel directly with the given tab.
  static Future<void> open(BuildContext context, {int tab = 0}) {
    return showDiagnosticsPanel(context, initialTab: tab);
  }

  @override
  State<DiagnosticsBar> createState() => _DiagnosticsBarState();
}

class _DiagnosticsBarState extends State<DiagnosticsBar> {
  final _service = DiagnosticsService.instance;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onChange);
  }

  @override
  void dispose() {
    _service.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark
        ? AppTheme.surfaceDark.withValues(alpha: 0.94)
        : AppTheme.cardLight.withValues(alpha: 0.96);
    final border = isDark ? AppTheme.borderDark : AppTheme.borderLight;

    final failed = _service.failedRequests;
    final errors = _service.errorLogCount;
    final inFlight = _service.inFlight;

    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: border),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.40 : 0.08),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        // The settings sidebar is only ~174px wide; scrolling instead of
        // stretching guarantees no RenderFlex overflow when badges appear.
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const ClampingScrollPhysics(),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (inFlight > 0) ...[
                const Padding(
                  padding: EdgeInsets.only(left: 3),
                  child: SizedBox(
                    width: 9,
                    height: 9,
                    child: CircularProgressIndicator(strokeWidth: 1.5),
                  ),
                ),
                const SizedBox(width: 3),
              ],
              _BarButton(
                label: 'Stats',
                icon: Icons.insights_rounded,
                onTap: () => showDiagnosticsPanel(context, initialTab: 0),
              ),
              _BarButton(
                label: 'Net',
                icon: Icons.http_rounded,
                badge: failed,
                badgeColor: AppTheme.coralColor,
                onTap: () => showDiagnosticsPanel(context, initialTab: 1),
              ),
              _BarButton(
                label: 'Logs',
                icon: Icons.bug_report_rounded,
                badge: errors,
                badgeColor: AppTheme.coralColor,
                tooltip: 'Open error logs',
                onTap: () => showDiagnosticsPanel(context, initialTab: 2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BarButton extends StatelessWidget {
  const _BarButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.badge = 0,
    this.badgeColor = Colors.redAccent,
    this.tooltip,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final int badge;
  final Color badgeColor;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip ?? label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 11, color: AppTheme.textSecondary),
              const SizedBox(width: 3),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textSecondary,
                ),
              ),
              if (badge > 0) ...[
                const SizedBox(width: 3),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    badge > 99 ? '99+' : '$badge',
                    style: TextStyle(
                      fontSize: 8.5,
                      fontWeight: FontWeight.w700,
                      color: badgeColor,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showDiagnosticsPanel(BuildContext context, {int initialTab = 0}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.25),
    builder: (_) => _DiagnosticsPanel(initialTab: initialTab),
  );
}

class _DiagnosticsPanel extends StatefulWidget {
  const _DiagnosticsPanel({this.initialTab = 0});
  final int initialTab;

  @override
  State<_DiagnosticsPanel> createState() => _DiagnosticsPanelState();
}

class _DiagnosticsPanelState extends State<_DiagnosticsPanel> {
  final _service = DiagnosticsService.instance;
  late int _tab = widget.initialTab;
  bool _errorsOnlyNetwork = false;
  int _logLevelFilter = 0; // 0 all, 1 info+, 2 warn+, 3 errors only
  int? _expandedLogIndex;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onChange);
  }

  @override
  void dispose() {
    _service.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  Future<void> _copyAll() async {
    final buffer = StringBuffer();
    if (_tab == 1) {
      for (final e in _service.network) {
        buffer.writeln('${e.timestamp.toIso8601String()} ${e.method} ${e.url} '
            '-> ${e.error ?? e.statusCode} (${e.durationMs}ms)'
            '${e.note == null ? '' : ' | ${e.note}'}');
      }
    } else {
      for (final l in _service.logs) {
        buffer.writeln(l.toString());
      }
    }
    await Clipboard.setData(ClipboardData(text: buffer.toString()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Copied to clipboard')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface =
        isDark ? AppTheme.surfaceElevatedDark : AppTheme.surfaceLight;

    return Dialog(
      alignment: Alignment.bottomLeft,
      insetPadding:
          const EdgeInsets.only(left: 12, bottom: 40, right: 12, top: 24),
      backgroundColor: isDark ? AppTheme.baseDark : AppTheme.surfaceLight,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: SizedBox(
        width: 820,
        height: 500,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── Header ──
            Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
              decoration: BoxDecoration(
                color: surface,
                border: Border(
                  bottom: BorderSide(
                    color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
                  ),
                ),
              ),
              child: Row(
                children: [
                  const Icon(Icons.monitor_heart_rounded,
                      size: 15, color: AppTheme.primaryColor),
                  const SizedBox(width: 7),
                  const Text(
                    'Diagnostics',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 14),
                  _TabChip(
                    label: 'Stats',
                    selected: _tab == 0,
                    onTap: () => setState(() => _tab = 0),
                  ),
                  const SizedBox(width: 6),
                  _TabChip(
                    label: 'Network',
                    selected: _tab == 1,
                    onTap: () => setState(() => _tab = 1),
                  ),
                  const SizedBox(width: 6),
                  _TabChip(
                    label: 'Logs',
                    selected: _tab == 2,
                    onTap: () => setState(() => _tab = 2),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Copy visible tab to clipboard',
                    icon: const Icon(Icons.copy_rounded, size: 15),
                    onPressed: _copyAll,
                  ),
                  IconButton(
                    tooltip: 'Test macOS notification delivery',
                    icon: const Icon(Icons.notifications_active_outlined,
                        size: 15),
                    onPressed: () async {
                      await NotificationService.instance.ensurePermission();
                      await NotificationService.instance.show(
                        title: 'Clipboard Manager notifications',
                        body: 'Notifications are working. Capture and storage failures will alert you here.',
                      );
                    },
                  ),
                  IconButton(
                    tooltip: 'Clear all buffers',
                    icon: const Icon(Icons.delete_sweep_rounded, size: 16),
                    onPressed: () => _service.clearAll(),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close_rounded, size: 17),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
            ),
            Expanded(
              // Build only the selected tab. With IndexedStack all three tabs
              // were built on every frame, so a failure inside Stats (a null
              // unwrap) replaced the entire diagnostics dialog with the
              // "clip failed to render" placeholder and made the Logs tab look
              // broken even when the log buffer was full.
              child: switch (_tab) {
                0 => _buildStats(isDark),
                1 => _buildNetwork(isDark),
                _ => _buildLogs(isDark),
              },
            ),
          ],
        ),
      ),
    );
  }

  // ────────────────────────── Stats tab ──────────────────────────

  /// Optional: the clipboard provider is not wired in every engine that can
  /// open this panel, so a missing provider degrades to "no clipboard group"
  /// instead of throwing.
  ClipboardProvider? _clipboard(BuildContext context) {
    try {
      return Provider.of<ClipboardProvider>(context, listen: true);
    } catch (_) {
      return null;
    }
  }

  Widget _buildClipboardGroup(ClipboardProvider cp, bool isDark) {
    final pb = cp.pocketBaseService;
    // Database-wide counters fetched from PocketBase; falls back to the
    // in-memory page when the queries fail (server restarting, etc.).
    final fallback = StatisticsService(
      items: cp.items,
      tags: cp.tags.map((t) => t.name).toList(),
    );
    return FutureBuilder<Map<String, int>>(
      future: pb.getSidebarStats(favoritesTagId: cp.favoritesTagId),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          debugPrint('Diagnostics sidebar stats failed: ${snapshot.error}');
        }
        final db = snapshot.data;
        final total = db?['total'] ?? fallback.totalItems;
        final copies = db?['copies'] ?? fallback.totalCopyEvents;
        final favorites = db?['favorites'] ?? fallback.favoritedCount;
        final aiCount = db?['aiAnalyzed'] ?? fallback.aiAnalyzedCount;
        final cs = cp.clipboardService;
        return _ClipboardGroupContent(
          cp: cp,
          isDark: isDark,
          total: total,
          copies: copies,
          favorites: favorites,
          aiCount: aiCount,
          fallbackBreakdown: fallback.contentTypeBreakdown,
          captureHealthy: cs.isCaptureHealthy,
          captureFailures: cs.consecutiveFailures,
          lastClipAt: cs.lastSuccessfulSaveAt,
        );
      },
    );
  }

  Widget _buildStats(bool isDark) {
    final s = _service;
    final successRate = s.totalRequests == 0
        ? 100.0
        : ((s.totalRequests - s.failedRequests) / s.totalRequests) * 100;

    final cards = <(String, String, IconData, Color)>[
      (
        'Uptime',
        _fmtDuration(s.uptime),
        Icons.schedule_rounded,
        AppTheme.primaryColor
      ),
      (
        'Requests',
        '${s.totalRequests}',
        Icons.http_rounded,
        const Color(0xFF4C8DFF)
      ),
      (
        'Failed',
        '${s.failedRequests}',
        Icons.error_outline_rounded,
        Colors.redAccent
      ),
      (
        'Success',
        '${successRate.toStringAsFixed(1)}%',
        Icons.check_circle_outline_rounded,
        Colors.green
      ),
      (
        'Avg latency',
        '${s.avgDurationMs.toStringAsFixed(0)} ms',
        Icons.speed_rounded,
        const Color(0xFFF0A93B)
      ),
      ('In flight', '${s.inFlight}', Icons.sync_rounded, AppTheme.emeraldColor),
      (
        'Log entries',
        '${s.logs.length}',
        Icons.notes_rounded,
        AppTheme.primaryColor
      ),
      (
        'Errors logged',
        '${s.errorLogCount}',
        Icons.bug_report_rounded,
        Colors.redAccent
      ),
    ];

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: cards
              .map((c) => _StatCard(
                    label: c.$1,
                    value: c.$2,
                    icon: c.$3,
                    color: c.$4,
                    isDark: isDark,
                  ))
              .toList(),
        ),
        const SizedBox(height: 18),
        if (_clipboard(context) case final ClipboardProvider cp)
          _buildClipboardGroup(cp, isDark),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _BreakdownCard(
                title: 'Status codes',
                isDark: isDark,
                data: s.statusBreakdown,
                emptyText: 'No requests recorded yet.',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _BreakdownCard(
                title: 'Top hosts',
                isDark: isDark,
                data: Map.fromEntries(
                  s.hostBreakdown.entries.take(8),
                ),
                emptyText: 'No requests recorded yet.',
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: _cardDecoration(isDark),
          child: const Text(
            'The Network and Logs buffers are per window (main dock and '
            'settings run in separate engines) and reset on app restart. '
            'Failed requests are mirrored into the Logs tab automatically.',
            style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
          ),
        ),
      ],
    );
  }

  // ────────────────────────── Network tab ──────────────────────────

  Widget _buildNetwork(bool isDark) {
    final entries =
        _service.network.where((e) => !_errorsOnlyNetwork || e.failed).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
          child: Row(
            children: [
              FilterChip(
                label: const Text('All', style: TextStyle(fontSize: 11)),
                selected: !_errorsOnlyNetwork,
                onSelected: (_) => setState(() => _errorsOnlyNetwork = false),
                visualDensity: VisualDensity.compact,
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: Text(
                  'Failures (${_service.failedRequests})',
                  style: const TextStyle(fontSize: 11),
                ),
                selected: _errorsOnlyNetwork,
                onSelected: (_) => setState(() => _errorsOnlyNetwork = true),
                visualDensity: VisualDensity.compact,
              ),
              const Spacer(),
              if (_service.inFlight > 0)
                Text(
                  '${_service.inFlight} in flight',
                  style: const TextStyle(
                      fontSize: 11, color: AppTheme.textSecondary),
                ),
            ],
          ),
        ),
        Expanded(
          child: entries.isEmpty
              ? const Center(
                  child: Text('No network activity recorded.',
                      style: TextStyle(
                          fontSize: 12, color: AppTheme.textSecondary)),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
                  itemCount: entries.length,
                  itemBuilder: (context, i) =>
                      _NetworkTile(entry: entries[i], isDark: isDark),
                ),
        ),
      ],
    );
  }

  // ────────────────────────── Logs tab ──────────────────────────

  Widget _buildLogs(bool isDark) {
    final entries = _service.logs.where((l) {
      switch (_logLevelFilter) {
        case 1:
          return l.level.index >= DiagLevel.info.index;
        case 2:
          return l.level.index >= DiagLevel.warn.index;
        case 3:
          return l.level == DiagLevel.error;
        default:
          return true;
      }
    }).toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
          child: Row(
            children: [
              for (final (i, label) in const [
                (0, 'All'),
                (1, 'Info+'),
                (2, 'Warn+'),
                (3, 'Errors'),
              ]) ...[
                FilterChip(
                  label: Text(label, style: const TextStyle(fontSize: 11)),
                  selected: _logLevelFilter == i,
                  onSelected: (_) => setState(() => _logLevelFilter = i),
                  visualDensity: VisualDensity.compact,
                ),
                const SizedBox(width: 8),
              ],
              const Spacer(),
              Text(
                '${_service.logs.length} records',
                style: const TextStyle(
                    fontSize: 11, color: AppTheme.textSecondary),
              ),
            ],
          ),
        ),
        Expanded(
          child: entries.isEmpty
              ? const Center(
                  child: Text('No log records.',
                      style: TextStyle(
                          fontSize: 12, color: AppTheme.textSecondary)),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
                  itemCount: entries.length,
                  itemBuilder: (context, i) {
                    final entry = entries[i];
                    final expanded = _expandedLogIndex == i;
                    return _LogTile(
                      entry: entry,
                      isDark: isDark,
                      expanded: expanded,
                      onTap: () => setState(
                          () => _expandedLogIndex = expanded ? null : i),
                    );
                  },
                ),
        ),
      ],
    );
  }

  BoxDecoration _cardDecoration(bool isDark) {
    return BoxDecoration(
      color: isDark
          ? AppTheme.surfaceElevatedDark.withValues(alpha: 0.6)
          : AppTheme.cardLight,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(
        color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
      ),
    );
  }
}

class _ClipboardGroupContent extends StatelessWidget {
  const _ClipboardGroupContent({
    required this.cp,
    required this.isDark,
    required this.total,
    required this.copies,
    required this.favorites,
    required this.aiCount,
    required this.fallbackBreakdown,
    required this.captureHealthy,
    required this.captureFailures,
    required this.lastClipAt,
  });

  final ClipboardProvider cp;
  final bool isDark;
  final int total;
  final int copies;
  final int favorites;
  final int aiCount;
  final Map<ContentType, int> fallbackBreakdown;
  final bool captureHealthy;
  final int captureFailures;
  final DateTime? lastClipAt;

  static String _contentTypeLabel(ContentType type) {
    switch (type) {
      case ContentType.plain:
        return 'Text';
      case ContentType.url:
        return 'URLs';
      case ContentType.code:
        return 'Code';
      case ContentType.json:
        return 'JSON';
      case ContentType.email:
        return 'Email';
      case ContentType.filePath:
        return 'Files';
    }
  }

  @override
  Widget build(BuildContext context) {
    final cards = <(String, String, IconData, Color)>[
      (
        'Clips',
        total == 1000 || total == 500 ? '$total+' : '$total',
        Icons.content_copy_outlined,
        AppTheme.primaryColor,
      ),
      (
        'Copy events',
        copies == 1000 || copies == 500 ? '$copies+' : '$copies',
        Icons.copy_all_outlined,
        const Color(0xFF4C8DFF),
      ),
      (
        'Favorites',
        '$favorites',
        Icons.star_outline,
        const Color(0xFFF0A93B),
      ),
      (
        'AI analyzed',
        '$aiCount',
        Icons.auto_awesome_outlined,
        AppTheme.emeraldColor,
      ),
      (
        'Tags',
        '${cp.tags.length}',
        Icons.label_outline_rounded,
        AppTheme.primaryColor,
      ),
      (
        'Capture',
        captureHealthy ? 'Healthy' : '$captureFailures fails',
        captureHealthy
            ? Icons.check_circle_outline_rounded
            : Icons.error_outline_rounded,
        captureHealthy ? AppTheme.emeraldColor : Colors.redAccent,
      ),
      (
        'Last clip',
        lastClipAt == null ? '—' : _fmtTime(lastClipAt!),
        Icons.schedule_send_outlined,
        AppTheme.primaryColor,
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 4, bottom: 8),
          child: Text(
            'CLIPBOARD',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              color: AppTheme.textSecondary,
            ),
          ),
        ),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: cards
              .map((c) => _StatCard(
                    label: c.$1,
                    value: c.$2,
                    icon: c.$3,
                    color: c.$4,
                    isDark: isDark,
                  ))
              .toList(),
        ),
        const SizedBox(height: 10),
        _BreakdownCard(
          title: 'Content types',
          isDark: isDark,
          data: {
            for (final entry in fallbackBreakdown.entries)
              _contentTypeLabel(entry.key): entry.value,
          },
          emptyText: 'No clips in memory yet.',
        ),
      ],
    );
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.primaryColor.withValues(alpha: 0.18)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? AppTheme.primaryColor : AppTheme.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
    required this.isDark,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 170,
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: isDark
            ? AppTheme.surfaceElevatedDark.withValues(alpha: 0.6)
            : AppTheme.cardLight,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 13, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 10.5, color: AppTheme.textSecondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: isDark ? AppTheme.textBright : AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _BreakdownCard extends StatelessWidget {
  const _BreakdownCard({
    required this.title,
    required this.data,
    required this.isDark,
    required this.emptyText,
  });

  final String title;
  final Map<String, int> data;
  final bool isDark;
  final String emptyText;

  @override
  Widget build(BuildContext context) {
    final max = data.values.fold<int>(0, (a, b) => a > b ? a : b);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark
            ? AppTheme.surfaceElevatedDark.withValues(alpha: 0.6)
            : AppTheme.cardLight,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style:
                  const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          if (data.isEmpty)
            Text(emptyText,
                style: const TextStyle(
                    fontSize: 11, color: AppTheme.textSecondary))
          else
            ...data.entries.map(
              (e) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 78,
                      child: Text(
                        e.key,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 10.5,
                            fontFamily: 'monospace',
                            color: AppTheme.textSecondary),
                      ),
                    ),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: max == 0 ? 0 : e.value / max,
                          minHeight: 6,
                          backgroundColor:
                              AppTheme.primaryColor.withValues(alpha: 0.10),
                          valueColor: AlwaysStoppedAnimation<Color>(
                            _barColor(e.key),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 34,
                      child: Text(
                        '${e.value}',
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textSecondary),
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

  Color _barColor(String key) {
    switch (key) {
      case '2xx':
        return Colors.green;
      case '3xx':
        return const Color(0xFF4C8DFF);
      case '4xx':
        return const Color(0xFFF0A93B);
      case '5xx':
      case 'network':
        return Colors.redAccent;
      default:
        return AppTheme.primaryColor;
    }
  }
}

class _NetworkTile extends StatelessWidget {
  const _NetworkTile({required this.entry, required this.isDark});

  final NetworkEntry entry;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final failed = entry.failed;
    // Discovery probes are expected to miss when the service isn't running, so
    // they render neutral instead of red (they also don't count as failures).
    final statusColor = entry.soft
        ? (entry.isFailureLike ? AppTheme.textSecondary : Colors.green)
        : (failed
            ? Colors.redAccent
            : ((entry.statusCode ?? 200) >= 300
                ? const Color(0xFFF0A93B)
                : Colors.green));

    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        color: isDark
            ? AppTheme.surfaceElevatedDark.withValues(alpha: 0.45)
            : AppTheme.cardLight,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: failed
              ? Colors.redAccent.withValues(alpha: 0.35)
              : (isDark ? AppTheme.borderDark : AppTheme.borderLight),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    entry.method,
                    style: const TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        fontFamily: 'monospace',
                        color: AppTheme.primaryColor),
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    entry.shortStatus,
                    style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        fontFamily: 'monospace',
                        color: statusColor),
                  ),
                ),
                if (entry.soft) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: AppTheme.textSecondary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'probe',
                      style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          fontFamily: 'monospace',
                          color: AppTheme.textSecondary),
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    entry.url,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        color: AppTheme.textPrimary),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${entry.durationMs} ms',
                  style: TextStyle(
                      fontSize: 10,
                      fontFamily: 'monospace',
                      color:
                          failed ? Colors.redAccent : AppTheme.textSecondary),
                ),
                if (entry.responseBytes != null) ...[
                  const SizedBox(width: 6),
                  Text(
                    _fmtBytes(entry.responseBytes!),
                    style: const TextStyle(
                        fontSize: 10,
                        fontFamily: 'monospace',
                        color: AppTheme.textSecondary),
                  ),
                ],
                const SizedBox(width: 6),
                Text(
                  _fmtTime(entry.timestamp),
                  style: const TextStyle(
                      fontSize: 10, color: AppTheme.textSecondary),
                ),
              ],
            ),
            if (entry.error != null) ...[
              const SizedBox(height: 5),
              Text(
                entry.error!,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10.5, color: Colors.redAccent),
              ),
            ],
            if (entry.note != null && entry.note!.isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(
                entry.note!,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 10,
                    fontFamily: 'monospace',
                    color: AppTheme.textSecondary),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LogTile extends StatelessWidget {
  const _LogTile({
    required this.entry,
    required this.isDark,
    required this.expanded,
    required this.onTap,
  });

  final DiagLogEntry entry;
  final bool isDark;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = entry.level.color;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: Container(
        margin: const EdgeInsets.only(bottom: 3),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: isDark
              ? AppTheme.surfaceElevatedDark.withValues(alpha: 0.45)
              : AppTheme.cardLight,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: entry.level == DiagLevel.error
                ? Colors.redAccent.withValues(alpha: 0.30)
                : (isDark ? AppTheme.borderDark : AppTheme.borderLight),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    entry.level.label,
                    style: TextStyle(
                        fontSize: 9, fontWeight: FontWeight.w800, color: color),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  entry.tag,
                  style: const TextStyle(
                      fontSize: 10,
                      fontFamily: 'monospace',
                      color: AppTheme.textSecondary),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    entry.message,
                    maxLines: expanded ? null : 1,
                    overflow:
                        expanded ? TextOverflow.visible : TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _fmtTime(entry.timestamp),
                  style: const TextStyle(
                      fontSize: 10, color: AppTheme.textSecondary),
                ),
              ],
            ),
            if (expanded && entry.error != null) ...[
              const SizedBox(height: 6),
              SelectableText(
                entry.error!,
                style: TextStyle(
                  fontSize: 10.5,
                  fontFamily: 'monospace',
                  color: color,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ────────────────────────── Formatters ──────────────────────────

String _fmtTime(DateTime ts) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(ts.hour)}:${two(ts.minute)}:${two(ts.second)}';
}

String _fmtBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String _fmtDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60);
  if (h > 0) return '${h}h ${m}m';
  if (m > 0) return '${m}m ${s}s';
  return '${s}s';
}
