import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/clipboard_provider.dart';
import '../services/statistics_service.dart';
import '../utils/content_type_detector.dart';
import '../utils/theme.dart';

class StatisticsScreen extends StatelessWidget {
  const StatisticsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ClipboardProvider>();
    final stats = StatisticsService(
      items: provider.items,
      tags: provider.tags.map((t) => t.name).toList(),
    );

    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: isDark ? AppTheme.baseDark : AppTheme.surfaceLight,
      appBar: AppBar(
        title: const Text('Statistics', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, size: 18),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _SummaryRow(stats: stats),
          const SizedBox(height: 16),
          _ActivityChart(stats: stats),
          const SizedBox(height: 16),
          _ContentTypeBreakdown(stats: stats),
          const SizedBox(height: 16),
          _TopCopiedItems(stats: stats),
        ],
      ),
    );
  }
}

// ── Summary cards: total items, total copies, favorites, AI analyzed ──
class _SummaryRow extends StatelessWidget {
  final StatisticsService stats;
  const _SummaryRow({required this.stats});

  @override
  Widget build(BuildContext context) {
    final cards = [
      _StatCard(
        icon: Icons.content_copy,
        label: 'Total Items',
        value: stats.totalItems.toString(),
      ),
      _StatCard(
        icon: Icons.copy_all,
        label: 'Copy Events',
        value: stats.totalCopyEvents.toString(),
      ),
      _StatCard(
        icon: Icons.star,
        label: 'Favorites',
        value: stats.favoritedCount.toString(),
      ),
      _StatCard(
        icon: Icons.auto_awesome,
        label: 'AI Analyzed',
        value: stats.aiAnalyzedCount.toString(),
      ),
    ];

    return GridView.count(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: 4,
      childAspectRatio: 1.0,
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      children: cards,
    );
  }
}

class _StatCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _StatCard({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: isDark
          ? AppTheme.glassyDark(context)
          : AppTheme.glassyLight(context),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 20, color: AppTheme.primaryColor),
          const SizedBox(height: 6),
          Text(
            value,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: AppTheme.textSecondary,
                ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

// ── 7-day activity bar chart ──
class _ActivityChart extends StatelessWidget {
  final StatisticsService stats;
  const _ActivityChart({required this.stats});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dailyData = stats.itemsPerDay(days: 7);
    final maxCount = dailyData.isEmpty
        ? 1.0
        : dailyData.map((d) => d.count).reduce((a, b) => a > b ? a : b).toDouble();

    final dayLabels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: isDark
          ? AppTheme.glassyDark(context)
          : AppTheme.glassyLight(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.bar_chart, size: 18, color: AppTheme.primaryColor),
              const SizedBox(width: 8),
              Text(
                'Last 7 Days',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const Spacer(),
              Text(
                'Avg ${stats.avgCopiesPerItem.toStringAsFixed(1)}/item',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: AppTheme.textSecondary,
                    ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 120,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (int i = 0; i < dailyData.length; i++) ...[
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text(
                          '${dailyData[i].count}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 4),
                        Container(
                          width: double.infinity,
                          height: maxCount > 0
                              ? (dailyData[i].count / maxCount) * 80
                              : 0,
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          decoration: BoxDecoration(
                            color: AppTheme.primaryColor.withValues(
                              alpha: dailyData[i].count > 0 ? 0.8 : 0.15,
                            ),
                            borderRadius: const BorderRadius.only(
                              topLeft: Radius.circular(4),
                              topRight: Radius.circular(4),
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          dayLabels[dailyData[i].date.weekday - 1],
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: isDark
                                    ? AppTheme.textSecondary
                                    : AppTheme.textSecondary,
                              ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Content type breakdown (horizontal bars) ──
class _ContentTypeBreakdown extends StatelessWidget {
  final StatisticsService stats;
  const _ContentTypeBreakdown({required this.stats});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final breakdown = stats.contentTypeBreakdown;
    final total = breakdown.values.fold(0, (a, b) => a + b);
    final sortedEntries = breakdown.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final typeIcons = {
      ContentType.plain: Icons.text_snippet,
      ContentType.url: Icons.link,
      ContentType.code: Icons.code,
      ContentType.json: Icons.data_object,
      ContentType.email: Icons.email,
      ContentType.filePath: Icons.folder_open,
    };
    final typeLabels = {
      ContentType.plain: 'Plain Text',
      ContentType.url: 'URLs',
      ContentType.code: 'Code',
      ContentType.json: 'JSON',
      ContentType.email: 'Email',
      ContentType.filePath: 'Files',
    };

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: isDark
          ? AppTheme.glassyDark(context)
          : AppTheme.glassyLight(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.pie_chart, size: 18, color: AppTheme.primaryColor),
              const SizedBox(width: 8),
              Text(
                'Content Types',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (total == 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                'No data yet',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: AppTheme.textFaint,
                    ),
              ),
            )
          else
            for (final entry in sortedEntries)
              if (entry.value > 0) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      Icon(typeIcons[entry.key], size: 14,
                          color: AppTheme.iconMutedDark),
                      const SizedBox(width: 6),
                      Text(typeLabels[entry.key] ?? entry.key.name),
                      const Spacer(),
                      Text(
                        '${entry.value} (${(entry.value / total * 100).round()}%)',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: isDark
                                    ? AppTheme.textSecondary
                                    : AppTheme.textSecondary,
                            ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: LinearProgressIndicator(
                    value: entry.value / total,
                    backgroundColor: isDark
                        ? AppTheme.cardDark
                        : AppTheme.borderLight,
                    valueColor:
                        const AlwaysStoppedAnimation<Color>(AppTheme.primaryColor),
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ],
        ],
      ),
    );
  }
}

// ── Top 5 most-copied items ──
class _TopCopiedItems extends StatelessWidget {
  final StatisticsService stats;
  const _TopCopiedItems({required this.stats});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topItems = stats.topCopiedItems;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: isDark
          ? AppTheme.glassyDark(context)
          : AppTheme.glassyLight(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.trending_up, size: 18, color: AppTheme.primaryColor),
              const SizedBox(width: 8),
              Text(
                'Most Copied',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const Spacer(),
              if (stats.mostActiveHour >= 0)
                Text(
                  'Peak hour: ${stats.mostActiveHour}:00',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppTheme.textSecondary,
                      ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (topItems.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                'No copy data yet',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: AppTheme.textFaint,
                    ),
              ),
            )
          else
            for (int i = 0; i < topItems.length; i++)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  radius: 14,
                  backgroundColor: AppTheme.primaryColor.withValues(alpha: 0.15),
                  child: Text(
                    '${i + 1}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.primaryColor,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                title: Text(
                  topItems[i].displayContent.isEmpty
                      ? '(image)'
                      : topItems[i].displayContent,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                trailing: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '${topItems[i].copiedAt.length}×',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.primaryColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}