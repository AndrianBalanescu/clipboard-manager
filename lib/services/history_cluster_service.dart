import '../models/clipboard_item.dart';
import 'secret_redaction_service.dart';

class ClusterGroup {
  final String title;
  final String description;
  final String reason;
  final List<ClipboardItem> items;
  final ClipboardItem canonicalItem;
  final List<ClipboardItem> redundantItems;

  const ClusterGroup({
    required this.title,
    required this.description,
    required this.reason,
    required this.items,
    required this.canonicalItem,
    required this.redundantItems,
  });
}

class HistoryClusterAnalysis {
  final List<ClusterGroup> editClusters;
  final List<ClipboardItem> transientSecrets;
  final List<ClipboardItem> exactDuplicates;
  final int totalScanned;

  const HistoryClusterAnalysis({
    required this.editClusters,
    required this.transientSecrets,
    required this.exactDuplicates,
    required this.totalScanned,
  });

  int get totalRedundantCount =>
      exactDuplicates.length +
      editClusters.fold(0, (sum, g) => sum + g.redundantItems.length);
}

class HistoryClusterService {
  static final HistoryClusterService instance = HistoryClusterService._();
  HistoryClusterService._();

  /// Analyzes clipboard items to discover duplicate clusters, iterative code edits, and transient secrets.
  HistoryClusterAnalysis analyze(List<ClipboardItem> items) {
    final exactDupes = <ClipboardItem>[];
    final seenExact = <String, ClipboardItem>{};
    final transientSecrets = <ClipboardItem>[];
    final clusters = <ClusterGroup>[];

    final uniqueItems = <ClipboardItem>[];

    // 1. Pass: Detect exact normalized duplicates & transient secrets
    for (final item in items) {
      final text = item.displayContent.trim();
      if (text.isEmpty) continue;

      // Check transient OTP (6-8 digits) or secrets
      if (_isTransientOtp(text) || SecretRedactionService.instance.containsSensitiveSecrets(text)) {
        transientSecrets.add(item);
      }

      if (seenExact.containsKey(text)) {
        exactDupes.add(item);
      } else {
        seenExact[text] = item;
        uniqueItems.add(item);
      }
    }

    // 2. Pass: Cluster iterative edits / near duplicates across unique items
    final visited = <String>{};

    for (int i = 0; i < uniqueItems.length; i++) {
      final current = uniqueItems[i];
      if (visited.contains(current.id)) continue;

      final currentText = current.displayContent.trim();
      if (currentText.length < 15) continue; // Skip very short strings

      final groupMembers = <ClipboardItem>[current];

      // Compare with subsequent window of items (time locality)
      final windowEnd = (i + 12 < uniqueItems.length) ? i + 12 : uniqueItems.length;
      for (int j = i + 1; j < windowEnd; j++) {
        final candidate = uniqueItems[j];
        if (visited.contains(candidate.id)) continue;

        final candidateText = candidate.displayContent.trim();
        final similarity = _computeJaccardSimilarity(currentText, candidateText);

        if (similarity >= 0.65) {
          groupMembers.add(candidate);
          visited.add(candidate.id);
        }
      }

      if (groupMembers.length > 1) {
        visited.add(current.id);
        // Canonical is the newest item (first in list)
        final canonical = groupMembers.first;
        final redundant = groupMembers.sublist(1);

        final preview = canonical.displayContent.length > 40
            ? '${canonical.displayContent.substring(0, 40)}...'
            : canonical.displayContent;

        clusters.add(ClusterGroup(
          title: 'Iterative Edits ($preview)',
          description: '${groupMembers.length} similar versions of text/code',
          reason: 'Iterative copy edits detected with >65% structural overlap',
          items: groupMembers,
          canonicalItem: canonical,
          redundantItems: redundant,
        ));
      }
    }

    return HistoryClusterAnalysis(
      editClusters: clusters,
      transientSecrets: transientSecrets,
      exactDuplicates: exactDupes,
      totalScanned: items.length,
    );
  }

  bool _isTransientOtp(String text) {
    final clean = text.replaceAll(RegExp(r'\s+'), '');
    return RegExp(r'^\d{4,8}$').hasMatch(clean);
  }

  double _computeJaccardSimilarity(String a, String b) {
    if (a == b) return 1.0;
    final setA = _tokenize(a);
    final setB = _tokenize(b);
    if (setA.isEmpty || setB.isEmpty) return 0.0;

    final intersection = setA.intersection(setB).length;
    final union = setA.union(setB).length;
    if (union == 0) return 0.0;
    return intersection / union;
  }

  Set<String> _tokenize(String s) {
    return s
        .toLowerCase()
        .split(RegExp(r"""[\s\n\r\t.,;:(){}\[\]"'=]+"""))
        .where((t) => t.length > 2)
        .toSet();
  }
}
