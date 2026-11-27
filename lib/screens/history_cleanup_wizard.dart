import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/clipboard_provider.dart';
import '../services/history_cluster_service.dart';
import '../services/retroactive_triage_service.dart';
import '../services/pocketbase_manager.dart';
import '../services/pocketbase_service.dart';
import '../utils/theme.dart';

class HistoryCleanupWizard extends StatefulWidget {
  const HistoryCleanupWizard({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog(
      context: context,
      builder: (ctx) => const HistoryCleanupWizard(),
    );
  }

  @override
  State<HistoryCleanupWizard> createState() => _HistoryCleanupWizardState();
}

class _HistoryCleanupWizardState extends State<HistoryCleanupWizard> {
  HistoryClusterAnalysis? _analysis;
  bool _isAnalyzing = true;
  bool _isSweeping = false;
  SweepProgress? _sweepProgress;
  final Set<String> _selectedForPurge = {};

  @override
  void initState() {
    super.initState();
    _runAnalysis();
  }

  void _runAnalysis() {
    setState(() => _isAnalyzing = true);
    final provider = context.read<ClipboardProvider>();
    final result = HistoryClusterService.instance.analyze(provider.items);

    setState(() {
      _analysis = result;
      _isAnalyzing = false;
      _selectedForPurge.clear();
      // Auto-select exact duplicates and redundant cluster items by default
      for (final item in result.exactDuplicates) {
        _selectedForPurge.add(item.id);
      }
      for (final cluster in result.editClusters) {
        for (final item in cluster.redundantItems) {
          _selectedForPurge.add(item.id);
        }
      }
    });
  }

  Future<void> _executeTriageSweep() async {
    setState(() {
      _isSweeping = true;
      _sweepProgress = null;
    });

    final pbService = PocketBaseService();
    await pbService.initialize(dataDir: PocketBaseManager().dataDir);
    await for (final progress in RetroactiveTriageService.instance.sweepUntriagedItems(pbService)) {
      if (!mounted) break;
      setState(() => _sweepProgress = progress);
    }

    if (mounted) {
      setState(() => _isSweeping = false);
      // Refresh items in provider
      context.read<ClipboardProvider>().loadItems();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Triage sweep complete! Categorized ${_sweepProgress?.categorized ?? 0} items.',
          ),
          backgroundColor: AppTheme.primaryColor,
        ),
      );
    }
  }

  Future<void> _executePurge() async {
    if (_selectedForPurge.isEmpty) return;

    final count = _selectedForPurge.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm History Cleanup'),
        content: Text(
          'Are you sure you want to permanently delete $count redundant items from your clipboard history? Your newest canonical items will be preserved.',
          style: const TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: Text('Delete $count Items', style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      final provider = context.read<ClipboardProvider>();
      final messenger = ScaffoldMessenger.of(context);

      for (final id in _selectedForPurge) {
        await provider.deleteItem(id);
      }

      messenger.showSnackBar(
        SnackBar(
          content: Text('Successfully cleaned $count redundant items from history!'),
          backgroundColor: Colors.green,
        ),
      );

      _runAnalysis();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final analysis = _analysis;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      backgroundColor: isDark ? AppTheme.surfaceDark : AppTheme.surfaceLight,
      child: Container(
        width: 700,
        height: 560,
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Title Header
            Row(
              children: [
                const Icon(Icons.auto_fix_high_rounded, size: 20, color: AppTheme.primaryColor),
                const SizedBox(width: 8),
                Text(
                  'Clipboard History Clean & Cluster Wizard',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: isDark ? AppTheme.textBright : AppTheme.textPrimary,
                  ),
                ),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () => Navigator.of(context).pop(),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Safely clean clutter by grouping iterative edits, collapsing duplicate text copies, and isolating transient secrets.',
              style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 10),

            // Triage Sweep Action Banner
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: isDark ? AppTheme.cardDark : Colors.blue.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.primaryColor.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.psychology_outlined, size: 18, color: AppTheme.primaryColor),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Jev Auto-Triage Sweep',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                        Text(
                          _isSweeping && _sweepProgress != null
                              ? 'Categorizing: ${_sweepProgress!.processed}/${_sweepProgress!.total} (${(_sweepProgress!.progressPercent * 100).toInt()}%)'
                              : 'Retroactively tag all legacy clips by category (Code, URL, Data, etc.)',
                          style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _isSweeping
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : TextButton.icon(
                          onPressed: _executeTriageSweep,
                          icon: const Icon(Icons.bolt, size: 14),
                          label: const Text('Run Sweep', style: TextStyle(fontSize: 11.5)),
                          style: TextButton.styleFrom(
                            foregroundColor: AppTheme.primaryColor,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          ),
                        ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Content Area
            if (_isAnalyzing)
              const Expanded(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 12),
                      Text('Scanning clipboard history for clusters...', style: TextStyle(fontSize: 12)),
                    ],
                  ),
                ),
              )
            else if (analysis == null || (analysis.editClusters.isEmpty && analysis.exactDuplicates.isEmpty && analysis.transientSecrets.isEmpty))
              Expanded(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_circle_outline_rounded, size: 48, color: Colors.green.shade400),
                      const SizedBox(height: 10),
                      const Text(
                        'Your clipboard history is pristine!',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Scanned ${analysis?.totalScanned ?? 0} items. No redundant clusters or exact duplicates found.',
                        style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              // Metric overview bar
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: AppTheme.primaryColor.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppTheme.primaryColor.withValues(alpha: 0.2)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _buildMetric('Total Scanned', '${analysis.totalScanned}', Icons.inventory_2_outlined),
                    _buildMetric('Edit Clusters', '${analysis.editClusters.length}', Icons.layers_outlined),
                    _buildMetric('Exact Dupes', '${analysis.exactDuplicates.length}', Icons.copy_rounded),
                    _buildMetric('Transient Secrets', '${analysis.transientSecrets.length}', Icons.shield_outlined),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Clusters List
              Expanded(
                child: ListView(
                  children: [
                    if (analysis.editClusters.isNotEmpty) ...[
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 4),
                        child: Text('ITERATIVE EDIT CLUSTERS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textSecondary)),
                      ),
                      ...analysis.editClusters.map((cluster) {
                        return Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          color: isDark ? AppTheme.baseDark : AppTheme.cardLight,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          child: ExpansionTile(
                            leading: const Icon(Icons.history_edu_rounded, size: 18, color: AppTheme.primaryColor),
                            title: Text(cluster.title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                            subtitle: Text(cluster.description, style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
                            children: [
                              Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('Keeping Canonical (Newest):', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Colors.green)),
                                    const SizedBox(height: 4),
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: Colors.green.withValues(alpha: 0.06),
                                        borderRadius: BorderRadius.circular(5),
                                        border: Border.all(color: Colors.green.withValues(alpha: 0.3)),
                                      ),
                                      child: Text(cluster.canonicalItem.displayContent, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
                                    ),
                                    const SizedBox(height: 8),
                                    Text('Older redundant versions (${cluster.redundantItems.length}):', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppTheme.textSecondary)),
                                    const SizedBox(height: 4),
                                    ...cluster.redundantItems.map((item) {
                                      final isSelected = _selectedForPurge.contains(item.id);
                                      return CheckboxListTile(
                                        dense: true,
                                        value: isSelected,
                                        contentPadding: EdgeInsets.zero,
                                        title: Text(item.displayContent, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
                                        onChanged: (val) {
                                          setState(() {
                                            if (val == true) {
                                              _selectedForPurge.add(item.id);
                                            } else {
                                              _selectedForPurge.remove(item.id);
                                            }
                                          });
                                        },
                                      );
                                    }),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],

                    if (analysis.exactDuplicates.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 4),
                        child: Text('EXACT DUPLICATES', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textSecondary)),
                      ),
                      ...analysis.exactDuplicates.map((item) {
                        final isSelected = _selectedForPurge.contains(item.id);
                        return CheckboxListTile(
                          dense: true,
                          value: isSelected,
                          title: Text(item.displayContent, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
                          subtitle: const Text('Exact text match of existing clip', style: TextStyle(fontSize: 10.5)),
                          onChanged: (val) {
                            setState(() {
                              if (val == true) {
                                _selectedForPurge.add(item.id);
                              } else {
                                _selectedForPurge.remove(item.id);
                              }
                            });
                          },
                        );
                      }),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 12),

              // Action Footer
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${_selectedForPurge.length} redundant items selected',
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppTheme.primaryColor),
                  ),
                  Row(
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        onPressed: _selectedForPurge.isEmpty ? null : _executePurge,
                        icon: const Icon(Icons.delete_sweep_rounded, size: 15),
                        label: Text('Purge Selected (${_selectedForPurge.length})', style: const TextStyle(fontSize: 12)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.red,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildMetric(String label, String value, IconData icon) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: AppTheme.primaryColor),
        const SizedBox(width: 6),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            Text(label, style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary)),
          ],
        ),
      ],
    );
  }
}
