import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/clipboard_provider.dart';
import '../utils/theme.dart';

class StatisticsScreen extends StatefulWidget {
  const StatisticsScreen({super.key});

  @override
  State<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends State<StatisticsScreen> {
  late Future<Map<String, dynamic>> _globalStats;
  late Future<Map<String, int>> _typeCounts;
  late Future<Map<String, dynamic>> _topCopied;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  void _loadAll() {
    final pb = context.read<ClipboardProvider>().pocketBaseService;
    _globalStats = pb.getClipboardStats();
    _typeCounts = pb.getGlobalContentTypeCounts();
    _topCopied = pb.getGlobalTopCopied();
  }

  void _refresh() {
    setState(_loadAll);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: isDark ? AppTheme.baseDark : AppTheme.surfaceLight,
      appBar: AppBar(
        title: const Text('Statistics',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
        actions: [
          IconButton(onPressed: _refresh, icon: const Icon(Icons.refresh))
        ],
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, size: 18),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FutureBuilder<Map<String, dynamic>>(
            future: _globalStats,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Text(
                    'Could not load global statistics: ${snapshot.error}');
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final data = snapshot.data!;
              final dailyCounts = (data['dailyCounts'] as List).cast<int>();
              return Column(children: [
                _GlobalSummaryRow(
                  total: data['total'] as int,
                  today: data['today'] as int,
                  last7Days: data['last7Days'] as int,
                ),
                const SizedBox(height: 16),
                _GlobalActivityChart(counts: dailyCounts),
              ]);
            },
          ),
          const SizedBox(height: 16),
          FutureBuilder<Map<String, int>>(
            future: _typeCounts,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Text(
                    'Could not load content types: ${snapshot.error}');
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              return _ContentTypeBreakdown(counts: snapshot.data!);
            },
          ),
          const SizedBox(height: 16),
          FutureBuilder<Map<String, dynamic>>(
            future: _topCopied,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Text('Could not load top copied: ${snapshot.error}');
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              return _TopCopiedItems(data: snapshot.data!);
            },
          ),
        ],
      ),
    );
  }
}

class _GlobalSummaryRow extends StatelessWidget {
  final int total;
  final int today;
  final int last7Days;

  const _GlobalSummaryRow({
    required this.total,
    required this.today,
    required this.last7Days,
  });

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, constraints) {
        final columns = constraints.maxWidth < 520 ? 1 : 3;
        return GridView.count(
          crossAxisCount: columns,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          childAspectRatio: columns == 1 ? 3.2 : 1.2,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          children: [
            _StatCard(
                icon: Icons.all_inbox, label: 'All-time', value: '$total'),
            _StatCard(icon: Icons.today, label: 'Today', value: '$today'),
            _StatCard(
                icon: Icons.date_range,
                label: 'Last 7 days',
                value: '$last7Days'),
          ],
        );
      });
}

class _GlobalActivityChart extends StatelessWidget {
  final List<int> counts;
  const _GlobalActivityChart({required this.counts});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final maxCount =
        counts.isEmpty ? 1 : counts.reduce((a, b) => a > b ? a : b);
    final start = DateTime(now.year, now.month, now.day)
        .subtract(const Duration(days: 6));
    const labels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: Theme.of(context).brightness == Brightness.dark
          ? AppTheme.glassyDark(context)
          : AppTheme.glassyLight(context),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Global clips · Last 7 days',
            style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 16),
        SizedBox(
            height: 110,
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              for (var i = 0; i < counts.length; i++)
                Expanded(
                    child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                      Text('${counts[i]}',
                          style: Theme.of(context).textTheme.bodySmall),
                      const SizedBox(height: 4),
                      Container(
                        height: maxCount == 0 ? 2 : counts[i] / maxCount * 70,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        decoration: const BoxDecoration(
                          color: AppTheme.primaryColor,
                          borderRadius:
                              BorderRadius.vertical(top: Radius.circular(4)),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(labels[start.add(Duration(days: i)).weekday - 1],
                          style: Theme.of(context).textTheme.bodySmall),
                    ])),
            ])),
      ]),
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
      decoration:
          isDark ? AppTheme.glassyDark(context) : AppTheme.glassyLight(context),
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

// ── Content type breakdown (global DB-wide counts via PB filters) ──
class _ContentTypeBreakdown extends StatelessWidget {
  final Map<String, int> counts;
  const _ContentTypeBreakdown({required this.counts});

  static const _labels = {
    'CODE': 'Code',
    'URL': 'URLs',
    'DATA': 'Data / JSON',
    'PROSE': 'Prose & Text',
    'OTHER': 'Other / Triage',
    'IMAGE': 'Images',
  };

  static const _icons = {
    'CODE': Icons.code,
    'URL': Icons.link,
    'DATA': Icons.data_object,
    'PROSE': Icons.text_snippet,
    'OTHER': Icons.category_outlined,
    'IMAGE': Icons.image_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sortedEntries = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final total = counts.values.fold<int>(0, (a, b) => a + b);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration:
          isDark ? AppTheme.glassyDark(context) : AppTheme.glassyLight(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.pie_chart,
                  size: 18, color: AppTheme.primaryColor),
              const SizedBox(width: 8),
              Text(
                'Content Types (entire database)',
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
                      Icon(_icons[entry.key],
                          size: 14, color: AppTheme.iconMutedDark),
                      const SizedBox(width: 6),
                      Text(_labels[entry.key] ?? entry.key),
                      const Spacer(),
                      Text(
                        '${entry.value} (${(entry.value / total * 100).round()}%)',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: AppTheme.textSecondary,
                            ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: LinearProgressIndicator(
                    value: entry.value / total,
                    backgroundColor:
                        isDark ? AppTheme.cardDark : AppTheme.borderLight,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                        AppTheme.primaryColor),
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

// ── Top 5 most-copied items across the entire database ──
class _TopCopiedItems extends StatelessWidget {
  final Map<String, dynamic> data;
  const _TopCopiedItems({required this.data});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topItems = (data['items'] as List).cast<dynamic>();
    final peakHour = data['peakHour'] as int? ?? -1;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration:
          isDark ? AppTheme.glassyDark(context) : AppTheme.glassyLight(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.trending_up,
                  size: 18, color: AppTheme.primaryColor),
              const SizedBox(width: 8),
              Text(
                'Most Copied (all items)',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const Spacer(),
              if (peakHour >= 0)
                Text(
                  'Peak hour: $peakHour:00',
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
                  backgroundColor:
                      AppTheme.primaryColor.withValues(alpha: 0.15),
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
