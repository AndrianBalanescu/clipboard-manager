import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/clipboard_item.dart';
import 'diagnostics_service.dart';

class ScoredItem<T> {
  final T item;
  final double score;

  const ScoredItem({required this.item, required this.score});
}

class EmbeddingTestResult {
  final bool success;
  final String message;
  final int? dimensions;
  final int? latencyMs;
  final List<double>? sampleVector;
  final String? errorDetails;

  const EmbeddingTestResult({
    required this.success,
    required this.message,
    this.dimensions,
    this.latencyMs,
    this.sampleVector,
    this.errorDetails,
  });
}

class VectorSearchService {
  static final VectorSearchService instance = VectorSearchService._();
  VectorSearchService._();

  /// Calculates cosine similarity between two numeric vectors
  static double cosineSimilarity(List<double> a, List<double> b) {
    if (a.isEmpty || b.isEmpty || a.length != b.length) return 0.0;
    double dot = 0.0;
    double normA = 0.0;
    double normB = 0.0;

    for (int i = 0; i < a.length; i++) {
      final valA = a[i];
      final valB = b[i];
      dot += valA * valB;
      normA += valA * valA;
      normB += valB * valB;
    }

    if (normA == 0.0 || normB == 0.0) return 0.0;
    return dot / (math.sqrt(normA) * math.sqrt(normB));
  }

  /// Instance alias for [cosineSimilarity]
  double computeCosineSimilarity(List<double> a, List<double> b) => cosineSimilarity(a, b);

  /// Test vector embedding endpoint connectivity and measure latency & dimensions
  Future<EmbeddingTestResult> testEmbedding({
    required String baseUrl,
    String? apiKey,
    required String model,
    String testText = 'Clipboard manager semantic search test vector',
  }) async {
    final stopwatch = Stopwatch()..start();
    final sanitizedBase = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (sanitizedBase.isEmpty) {
      return const EmbeddingTestResult(
        success: false,
        message: 'Base URL is required',
        errorDetails: 'Please enter a valid embedding base URL (e.g. http://127.0.0.1:11434/v1).',
      );
    }

    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (apiKey != null && apiKey.trim().isNotEmpty)
        'Authorization': 'Bearer ${apiKey.trim()}',
    };

    final embeddingUrl = sanitizedBase.endsWith('/embeddings')
        ? sanitizedBase
        : (sanitizedBase.endsWith('/v1')
            ? '$sanitizedBase/embeddings'
            : '$sanitizedBase/v1/embeddings');

    try {
      final body = jsonEncode({
        'model': model.trim().isNotEmpty ? model.trim() : 'BAAI/bge-m3',
        'input': testText,
      });

      final res = await DiagnosticsService.instance.trackRequest(
        'POST',
        Uri.parse(embeddingUrl),
        note: 'embedding test: ${model.trim()}',
        requestBody: body,
        timeout: const Duration(seconds: 12),
        send: () => http
            .post(Uri.parse(embeddingUrl), headers: headers, body: body),
      );

      stopwatch.stop();

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map && data['data'] is List && data['data'].isNotEmpty) {
          final first = data['data'][0];
          if (first is Map && first['embedding'] is List) {
            final vector = (first['embedding'] as List)
                .map((e) => (e as num).toDouble())
                .toList();
            return EmbeddingTestResult(
              success: true,
              message: 'Embedding OK (${vector.length} dimensions in ${stopwatch.elapsedMilliseconds}ms)',
              dimensions: vector.length,
              latencyMs: stopwatch.elapsedMilliseconds,
              sampleVector: vector.take(5).toList(),
            );
          }
        }
        return EmbeddingTestResult(
          success: false,
          message: 'Endpoint returned 200 OK but unexpected JSON format',
          errorDetails: res.body.length > 300 ? '${res.body.substring(0, 300)}...' : res.body,
          latencyMs: stopwatch.elapsedMilliseconds,
        );
      } else {
        // Fallback for Ollama native endpoint
        try {
          final parsed = Uri.parse(sanitizedBase);
          final origin = '${parsed.scheme}://${parsed.host}:${parsed.port}';
          final ollamaUrl = '$origin/api/embeddings';
          final oRes = await http
              .post(
                Uri.parse(ollamaUrl),
                headers: headers,
                body: jsonEncode({
                  'model': model.trim().isNotEmpty ? model.trim() : 'BAAI/bge-m3',
                  'prompt': testText,
                }),
              )
              .timeout(const Duration(seconds: 12));

          if (oRes.statusCode == 200) {
            final oData = jsonDecode(oRes.body);
            if (oData is Map && oData['embedding'] is List) {
              final vector = (oData['embedding'] as List)
                  .map((e) => (e as num).toDouble())
                  .toList();
              return EmbeddingTestResult(
                success: true,
                message: 'Ollama embedding OK (${vector.length} dimensions in ${stopwatch.elapsedMilliseconds}ms)',
                dimensions: vector.length,
                latencyMs: stopwatch.elapsedMilliseconds,
                sampleVector: vector.take(5).toList(),
              );
            }
          }
        } catch (_) {}

        String errorMsg = 'HTTP ${res.statusCode}: ${res.reasonPhrase ?? 'Failed'}';
        try {
          final errorData = jsonDecode(res.body);
          if (errorData is Map && errorData['error'] != null) {
            if (errorData['error'] is Map && errorData['error']['message'] != null) {
              errorMsg = errorData['error']['message'];
            } else if (errorData['error'] is String) {
              errorMsg = errorData['error'];
            }
          }
        } catch (_) {
          if (res.body.isNotEmpty) {
            errorMsg = res.body.length > 200 ? '${res.body.substring(0, 200)}...' : res.body;
          }
        }

        return EmbeddingTestResult(
          success: false,
          message: 'HTTP Error ${res.statusCode}',
          errorDetails: errorMsg,
          latencyMs: stopwatch.elapsedMilliseconds,
        );
      }
    } catch (e) {
      stopwatch.stop();
      return EmbeddingTestResult(
        success: false,
        message: 'Connection failed',
        errorDetails: e.toString(),
        latencyMs: stopwatch.elapsedMilliseconds,
      );
    }
  }

  /// Request vector embedding for the input text from an OpenAI/Ollama compatible endpoint
  Future<List<double>?> generateEmbedding(
    String text, {
    required String baseUrl,
    String? apiKey,
    String model = 'BAAI/bge-m3',
  }) async {
    // Strip file:// scheme noise: scheme-heavy low-entropy prefixes would
    // dominate similarity math and make path items cluster together
    // regardless of the files they point to (compass fallacy, 2026-11-28).
    final sanitizedText = text
        .split('\n')
        .map((l) => l.trim().replaceFirst(RegExp(r'^file://'), ''))
        .join('\n')
        .trim();
    if (sanitizedText.isEmpty) return null;

    final sanitizedBase = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (apiKey != null && apiKey.trim().isNotEmpty)
        'Authorization': 'Bearer ${apiKey.trim()}',
    };

    // 1. Try standard OpenAI /embeddings endpoint
    try {
      final embeddingUrl = sanitizedBase.endsWith('/embeddings')
          ? sanitizedBase
          : (sanitizedBase.endsWith('/v1')
              ? '$sanitizedBase/embeddings'
              : '$sanitizedBase/v1/embeddings');

      final body = jsonEncode({
        'model': model,
        'input': sanitizedText.length > 8000
            ? sanitizedText.substring(0, 8000)
            : sanitizedText,
      });

      final res = await DiagnosticsService.instance.trackRequest(
        'POST',
        Uri.parse(embeddingUrl),
        note: 'embedding: $model',
        requestBody: body,
        timeout: const Duration(seconds: 10),
        send: () => http
            .post(Uri.parse(embeddingUrl), headers: headers, body: body),
      );

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map && data['data'] is List && data['data'].isNotEmpty) {
          final first = data['data'][0];
          if (first is Map && first['embedding'] is List) {
            return (first['embedding'] as List)
                .map((e) => (e as num).toDouble())
                .toList();
          }
        }
      }
    } catch (e) {
      debugPrint('Standard /embeddings request failed: $e');
    }

    // 2. Try Ollama native /api/embeddings endpoint
    try {
      final parsed = Uri.parse(sanitizedBase);
      final origin = '${parsed.scheme}://${parsed.host}:${parsed.port}';
      final ollamaUrl = '$origin/api/embeddings';

      final body = jsonEncode({
        'model': model,
        'prompt': sanitizedText,
      });

      final res = await DiagnosticsService.instance.trackRequest(
        'POST',
        Uri.parse(ollamaUrl),
        note: 'embedding (Ollama native): $model',
        requestBody: body,
        timeout: const Duration(seconds: 10),
        send: () => http
            .post(Uri.parse(ollamaUrl), headers: headers, body: body),
      );

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map && data['embedding'] is List) {
          return (data['embedding'] as List)
              .map((e) => (e as num).toDouble())
              .toList();
        }
      }
    } catch (e) {
      debugPrint('Ollama /api/embeddings request failed: $e');
    }

    return null;
  }

  /// Ranks a list of clipboard items by cosine similarity against a query vector
  List<ScoredItem<ClipboardItem>> rankItems(
    List<double> queryVector,
    List<ClipboardItem> items, {
    double minScore = 0.20,
  }) {
    final scored = <ScoredItem<ClipboardItem>>[];

    for (final item in items) {
      final embedding = item.embedding;
      if (embedding == null || embedding.isEmpty) continue;

      final sim = cosineSimilarity(queryVector, embedding);
      if (sim >= minScore) {
        scored.add(ScoredItem(item: item, score: sim));
      }
    }

    // Sort descending by score
    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored;
  }
}
