import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'diagnostics_service.dart';

/// Result of sending a minimal chat completion to one model.
class ModelTestResult {
  const ModelTestResult({
    required this.ok,
    required this.model,
    required this.message,
    required this.details,
    required this.durationMs,
  });

  final bool ok;
  final String model;
  final String message;
  final String details;
  final int durationMs;

  static ModelTestResult failure({
    required String model,
    required String message,
    required String details,
    int durationMs = 0,
  }) =>
      ModelTestResult(
        ok: false,
        model: model,
        message: message,
        details: details,
        durationMs: durationMs,
      );
}

/// Chat-completion probing against an OpenAI-compatible endpoint.
///
/// Shared by the settings "Test Connection" button and the per-model test
/// buttons in the model picker, so both exercise the exact same code path.
class AiEndpointService {
  AiEndpointService._();

  static final AiEndpointService instance = AiEndpointService._();

  /// Normalizes whatever the user typed (full chat URL, /v1, bare origin)
  /// into the chat-completions URL for the endpoint.
  static String chatCompletionUrl(String baseUrl) {
    final sanitized = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (sanitized.endsWith('/chat/completions')) return sanitized;
    if (sanitized.endsWith('/v1')) return '$sanitized/chat/completions';
    if (sanitized.isEmpty) return '';
    return '$sanitized/v1/chat/completions';
  }

  /// Sends a one-turn completion to [model] and reports success, latency and
  /// the raw error body on failure. Never throws.
  Future<ModelTestResult> testModel({
    required String baseUrl,
    required String apiKey,
    required String model,
    String prompt = 'Reply with only the word OK.',
  }) async {
    final stopwatch = Stopwatch()..start();

    if (baseUrl.trim().isEmpty) {
      return ModelTestResult.failure(
        model: model,
        message: 'Base URL is required',
        details: 'Enter an OpenAI-compatible Base URL first.',
      );
    }
    if (model.trim().isEmpty) {
      return ModelTestResult.failure(
        model: model,
        message: 'No model selected',
        details: 'Pick a model to test.',
      );
    }

    final chatUrl = chatCompletionUrl(baseUrl);
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (apiKey.trim().isNotEmpty) 'Authorization': 'Bearer ${apiKey.trim()}',
    };

    try {
      final res = await DiagnosticsService.instance.trackRequest(
        'POST',
        Uri.parse(chatUrl),
        note: 'model test: $model',
        send: () => http.post(
          Uri.parse(chatUrl),
          headers: headers,
          body: jsonEncode({
            'model': model,
            'messages': [
              {'role': 'user', 'content': prompt}
            ],
          }),
        ),
      );

      stopwatch.stop();
      final elapsed = stopwatch.elapsedMilliseconds;

      if (res.statusCode == 200) {
        final reply = _extractReply(res.body);
        return ModelTestResult(
          ok: true,
          model: model,
          message: 'OK — $model responded in ${elapsed}ms',
          details: reply.isEmpty ? 'Empty response body.' : 'Reply: "$reply"',
          durationMs: elapsed,
        );
      }

      // Ollama native fallback: some local servers only expose /api/generate.
      // Gated to local hosts — probing a cloud provider with /api/generate
      // would send a pointless second request (with the bearer token) for an
      // endpoint that never exists there.
      if (isLocalBaseUrl(baseUrl)) {
        final ollama = await _tryOllamaNative(
          baseUrl: baseUrl,
          model: model,
          headers: headers,
          stopwatch: stopwatch,
        );
        if (ollama != null) return ollama;
      }

      return ModelTestResult.failure(
        model: model,
        message: 'HTTP ${res.statusCode} from $chatUrl',
        details: _errorFrom(res.body, res.statusCode),
        durationMs: elapsed,
      );
    } catch (e) {
      stopwatch.stop();
      DiagnosticsService.instance.error(
        'ai-test',
        'Model test failed for $model @ $chatUrl',
        error: e,
      );
      return ModelTestResult.failure(
        model: model,
        message: 'Connection failed (${stopwatch.elapsedMilliseconds}ms)',
        details: _describe(e),
        durationMs: stopwatch.elapsedMilliseconds,
      );
    }
  }

  /// True when [url] points at this machine (Ollama / LM Studio / llama.cpp
  /// style servers). Only these can speak the native `/api/generate` protocol.
  static bool isLocalBaseUrl(String url) {
    final host = Uri.tryParse(url.trim())?.host.toLowerCase() ?? '';
    return host.isEmpty ||
        host == 'localhost' ||
        host == '127.0.0.1' ||
        host == '::1' ||
        host == '0.0.0.0';
  }

  Future<ModelTestResult?> _tryOllamaNative({
    required String baseUrl,
    required String model,
    required Map<String, String> headers,
    required Stopwatch stopwatch,
  }) async {
    try {
      final parsed = Uri.parse(baseUrl.trim().replaceAll(RegExp(r'/+$'), ''));
      if (!parsed.hasScheme || parsed.host.isEmpty) return null;
      final origin = '${parsed.scheme}://${parsed.host}'
          '${parsed.port == 0 ? '' : ':${parsed.port}'}';
      final ollamaUrl = Uri.parse('$origin/api/generate');

      final res = await DiagnosticsService.instance.trackRequest(
        'POST',
        ollamaUrl,
        note: 'model test (Ollama native): $model',
        send: () => http.post(
          ollamaUrl,
          headers: headers,
          body: jsonEncode({
            'model': model,
            'prompt': 'Reply with only the word OK.',
            'stream': false,
          }),
        ),
      );
      if (res.statusCode != 200) return null;

      stopwatch.stop();
      final elapsed = stopwatch.elapsedMilliseconds;
      String reply = '';
      try {
        final data = jsonDecode(res.body);
        if (data is Map) reply = data['response']?.toString().trim() ?? '';
      } catch (_) {}

      return ModelTestResult(
        ok: true,
        model: model,
        message: 'OK (Ollama) — $model responded in ${elapsed}ms',
        details: reply.isEmpty ? 'Empty response.' : 'Reply: "$reply"',
        durationMs: elapsed,
      );
    } catch (_) {
      return null;
    }
  }

  static String _extractReply(String body) {
    try {
      final data = jsonDecode(body);
      if (data is Map &&
          data['choices'] is List &&
          (data['choices'] as List).isNotEmpty) {
        final choice = data['choices'][0];
        if (choice is Map) {
          final message = choice['message'];
          if (message is Map) {
            final content = message['content'];
            if (content is String) return content.trim();
          }
          final text = choice['text'];
          if (text is String) return text.trim();
        }
      }
    } catch (_) {}
    return '';
  }

  static String _errorFrom(String body, int statusCode) {
    try {
      final data = jsonDecode(body);
      if (data is Map && data['error'] != null) {
        final err = data['error'];
        if (err is Map && err['message'] != null) {
          return err['message'].toString();
        }
        if (err is String) return err;
      }
      if (data is Map && data['message'] != null) {
        return data['message'].toString();
      }
    } catch (_) {
      // Not JSON — fall through to the raw body.
    }
    final trimmed = body.trim();
    if (trimmed.isEmpty) return 'HTTP $statusCode with an empty body.';
    return trimmed.length > 400 ? '${trimmed.substring(0, 400)}…' : trimmed;
  }

  static String _describe(Object error) {
    if (error is http.ClientException) {
      return '${error.message}'
          '${error.uri == null ? '' : ' (${error.uri})'}';
    }
    if (error is TimeoutException) {
      return 'Request timed out after ${error.duration?.inSeconds ?? '?'}s.';
    }
    if (error is FormatException) {
      return 'Response was not valid JSON (${error.message}).';
    }
    return error.toString();
  }
}
