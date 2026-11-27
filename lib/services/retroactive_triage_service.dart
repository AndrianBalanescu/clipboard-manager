import '../models/clipboard_item.dart';
import 'pocketbase_service.dart';
import 'jev_triage_service.dart';

/// Progress event emitted during a retroactive triage sweep.
class SweepProgress {
  final int processed;
  final int total;
  final int categorized;
  final bool isComplete;

  const SweepProgress({
    required this.processed,
    required this.total,
    required this.categorized,
    this.isComplete = false,
  });

  double get progressPercent => total > 0 ? (processed / total) : 0.0;
}

/// Retroactive Triage Sweep: walks all untriaged clipboard items in PocketBase
/// and applies Tier 0 classification to populate `ai._triage`.
class RetroactiveTriageService {
  static final RetroactiveTriageService instance = RetroactiveTriageService._();
  RetroactiveTriageService._();

  bool _isSweeping = false;
  bool get isSweeping => _isSweeping;

  /// Runs the retroactive triage sweep over all untriaged items.
  /// Yields progress updates for UI progress bars.
  Stream<SweepProgress> sweepUntriagedItems(PocketBaseService pbService) async* {
    if (_isSweeping) return;
    _isSweeping = true;

    try {
      // 1. Fetch all untriaged items across all pages
      final allUntriaged = <ClipboardItem>[];
      int page = 1;
      const perPage = 1000;
      while (true) {
        final items = await pbService.getClipboardItems(page: page, perPage: perPage);
        allUntriaged.addAll(items.where((item) => item.triageCategory == null));
        if (items.length < perPage) break;
        page++;
      }
      final untriaged = allUntriaged;
      final total = untriaged.length;

      if (total == 0) {
        yield const SweepProgress(processed: 0, total: 0, categorized: 0, isComplete: true);
        _isSweeping = false;
        return;
      }

      int processed = 0;
      int categorized = 0;

      // Check once if S1 is configured & enabled for the sweep
      bool s1Enabled = false;
      String? s1Endpoint;
      String? s1Model;
      String? s1ApiKey;
      try {
        final settings = await pbService.getAppSettings();
        s1Enabled = settings['s1_enabled'] as bool? ?? false;
        s1Endpoint = settings['s1_endpoint'] as String?;
        s1Model = settings['s1_model'] as String?;
        s1ApiKey = settings['s1_api_key'] as String?;
      } catch (_) {}

      for (final item in untriaged) {
        final content = item.displayContent;
        if (content.isNotEmpty) {
          final verdict = await JevTriageService.instance.triage(
            content,
            sourceApp: item.sourceApp,
            enableS1: s1Enabled,
            s1Endpoint: s1Endpoint,
            s1Model: s1Model,
            s1ApiKey: s1ApiKey,
          );

          await pbService.updateRecordField(
            item.id,
            'ai',
            {
              '_triage': {
                'category': verdict.category,
                'confidence': verdict.confidence,
                'tags': verdict.suggestedTags,
                'transient': verdict.isTransient,
                'source_app': item.sourceApp ?? '',
                'triaged_at': DateTime.now().toIso8601String(),
              }
            },
          );
          categorized++;
        }
        processed++;

        // Yield progress periodically (every 5 items or on completion)
        if (processed % 5 == 0 || processed == total) {
          yield SweepProgress(
            processed: processed,
            total: total,
            categorized: categorized,
            isComplete: processed == total,
          );
        }
      }
    } finally {
      _isSweeping = false;
    }
  }
}
