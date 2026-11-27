import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/clipboard_item.dart';
import 'diagnostics_service.dart';
import 'vector_search_service.dart';

class RerankTestResult {
  final bool success;
  final String message;
  final int? latencyMs;
  final List<double>? scores;
  final String? errorDetails;

  const RerankTestResult({
    required this.success,
    required this.message,
    this.latencyMs,
    this.scores,
    this.errorDetails,
  });
}

class RerankService {
  static final RerankService instance = RerankService._();
  RerankService._();

  /// Test connectivity and scoring of the reranker endpoint
  Future<RerankTestResult> testRerank({
    required String endpoint,
    String? apiKey,
    required String model,
  }) async {
    final stopwatch = Stopwatch()..start();
    final sanitizedEndpoint = endpoint.trim().replaceAll(RegExp(r'/+$'), '');
    if (sanitizedEndpoint.isEmpty) {
      return const RerankTestResult(
        success: false,
        message: 'Rerank endpoint is required',
        errorDetails:
            'Please enter a valid rerank endpoint URL (e.g. http://127.0.0.1:8000/v1/rerank or https://api.cohere.ai/v1/rerank).',
      );
    }

    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (apiKey != null && apiKey.trim().isNotEmpty)
        'Authorization': 'Bearer ${apiKey.trim()}',
    };

    final rerankUrl = sanitizedEndpoint.endsWith('/rerank')
        ? sanitizedEndpoint
        : (sanitizedEndpoint.endsWith('/v1')
            ? '$sanitizedEndpoint/rerank'
            : '$sanitizedEndpoint/v1/rerank');

    try {
      final body = jsonEncode({
        'model': model.trim().isNotEmpty ? model.trim() : 'BAAI/bge-reranker-v2-m3',
        'query': 'clipboard copy paste history',
        'documents': [
          'A clipboard manager records copied snippets and text history.',
          'Recipe for chocolate chip cookies with organic butter.',
        ],
        'top_n': 2,
      });

      final res = await DiagnosticsService.instance.trackRequest(
        'POST',
        Uri.parse(rerankUrl),
        note: 'rerank test: ${model.trim()}',
        requestBody: body,
        timeout: const Duration(seconds: 12),
        send: () => http
            .post(Uri.parse(rerankUrl), headers: headers, body: body),
      );

      stopwatch.stop();

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map && data['results'] is List) {
          final results = data['results'] as List;
          final scores = <double>[];
          for (final r in results) {
            if (r is Map && r['relevance_score'] != null) {
              scores.add((r['relevance_score'] as num).toDouble());
            }
          }
          return RerankTestResult(
            success: true,
            message:
                'Reranker OK (${scores.length} items ranked in ${stopwatch.elapsedMilliseconds}ms: ${scores.map((s) => s.toStringAsFixed(2)).join(', ')})',
            latencyMs: stopwatch.elapsedMilliseconds,
            scores: scores,
          );
        }
        return RerankTestResult(
          success: false,
          message: 'Endpoint returned 200 OK but unexpected JSON format',
          errorDetails: res.body.length > 300 ? '${res.body.substring(0, 300)}...' : res.body,
          latencyMs: stopwatch.elapsedMilliseconds,
        );
      } else {
        String errorMsg = 'HTTP ${res.statusCode}: ${res.reasonPhrase ?? 'Failed'}';
        try {
          final errorData = jsonDecode(res.body);
          if (errorData is Map && errorData['error'] != null) {
            if (errorData['error'] is Map && errorData['error']['message'] != null) {
              errorMsg = errorData['error']['message'];
            } else if (errorData['error'] is String) {
              errorMsg = errorData['error'];
            }
          } else if (errorData is Map && errorData['message'] != null) {
            errorMsg = errorData['message'];
          }
        } catch (_) {
          if (res.body.isNotEmpty) {
            errorMsg = res.body.length > 200 ? '${res.body.substring(0, 200)}...' : res.body;
          }
        }

        return RerankTestResult(
          success: false,
          message: 'HTTP Error ${res.statusCode}',
          errorDetails: errorMsg,
          latencyMs: stopwatch.elapsedMilliseconds,
        );
      }
    } catch (e) {
      stopwatch.stop();
      return RerankTestResult(
        success: false,
        message: 'Connection failed',
        errorDetails: e.toString(),
        latencyMs: stopwatch.elapsedMilliseconds,
      );
    }
  }

  /// Reranks candidate clipboard items using an OpenAI/Cohere/BGE compatible rerank endpoint
  Future<List<ScoredItem<ClipboardItem>>> rerank({
    required String query,
    required List<ClipboardItem> items,
    required String endpoint,
    String? apiKey,
    String model = 'BAAI/bge-reranker-v2-m3',
    int topN = 15,
  }) async {
    if (items.isEmpty || query.trim().isEmpty) {
      return items.map((e) => ScoredItem(item: e, score: 1.0)).toList();
    }

    final candidateSlice = items.take(topN).toList();
    final documents = candidateSlice.map((item) {
      final text = item.displayContent;
      return text.length > 2000 ? text.substring(0, 2000) : text;
    }).toList();

    final sanitizedEndpoint = endpoint.trim().replaceAll(RegExp(r'/+$'), '');
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (apiKey != null && apiKey.trim().isNotEmpty)
        'Authorization': 'Bearer ${apiKey.trim()}',
    };

    final body = jsonEncode({
      'model': model,
      'query': query.trim(),
      'documents': documents,
      'top_n': candidateSlice.length,
    });

    try {
      final rerankUrl = sanitizedEndpoint.endsWith('/rerank')
          ? sanitizedEndpoint
          : (sanitizedEndpoint.endsWith('/v1')
              ? '$sanitizedEndpoint/rerank'
              : '$sanitizedEndpoint/v1/rerank');

      final res = await DiagnosticsService.instance.trackRequest(
        'POST',
        Uri.parse(rerankUrl),
        note: 'rerank: ${documents.length} documents',
        timeout: const Duration(seconds: 8),
        send: () => http
            .post(Uri.parse(rerankUrl), headers: headers, body: body),
      );

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map && data['results'] is List) {
          final results = data['results'] as List;
          final reranked = <ScoredItem<ClipboardItem>>[];

          for (final r in results) {
            if (r is Map && r['index'] != null && r['relevance_score'] != null) {
              final idx = (r['index'] as num).toInt();
              final score = (r['relevance_score'] as num).toDouble();
              if (idx >= 0 && idx < candidateSlice.length) {
                reranked.add(ScoredItem(item: candidateSlice[idx], score: score));
              }
            }
          }

          if (reranked.isNotEmpty) {
            reranked.sort((a, b) => b.score.compareTo(a.score));
            return reranked;
          }
        }
      }
    } catch (e) {
      debugPrint('Rerank request failed (falling back to vector/text order): $e');
    }

    // Fallback: return candidate items with default unit scores
    return candidateSlice.map((e) => ScoredItem(item: e, score: 1.0)).toList();
  }
}
