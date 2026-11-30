import 'dart:convert';
import 'package:http/http.dart' as http;
import 'diagnostics_service.dart';

/// Triage verdict returned for a clipboard item.
class TriageVerdict {
  final String category;
  final double confidence;
  final List<String> suggestedTags;
  final bool isTransient;
  final String reason;

  const TriageVerdict({
    required this.category,
    required this.confidence,
    this.suggestedTags = const [],
    this.isTransient = false,
    this.reason = '',
  });

  @override
  String toString() =>
      'TriageVerdict(category: $category, confidence: $confidence, tags: $suggestedTags, transient: $isTransient)';
}

/// S1 Triage & Classification Service.
///
/// Architecture:
/// - Tier 0 (Deterministic, 0ms, 0 cost, 100% offline): Fast pattern & regex guards
///   (URLs, JSON, source code patterns, OTPs, credentials).
/// - Tier 1 (S1 Decision Gateway or custom endpoint, 10-200ms): System 1 classification
///   via `/v1/systemone` or `/v1/decide` (local S1-Gateway on :8299, or optional third-party).
class JevTriageService {
  static final JevTriageService instance = JevTriageService._();
  JevTriageService._();

  /// Default fallback endpoint for S1 Gateway (local daemon)
  static const String defaultS1Endpoint = 'http://127.0.0.1:8299/v1/systemone';

  /// Tier 0: Deterministic local classification (0ms, 0 cost, 100% offline)
  TriageVerdict classifyTier0(String content, {String? sourceApp}) {
    final trimmed = content.trim();

    // URL detection
    if (_isUrl(trimmed)) {
      return const TriageVerdict(
        category: 'URL',
        confidence: 0.99,
        suggestedTags: ['link'],
      );
    }

    // JSON detection
    if (_isJson(trimmed)) {
      return const TriageVerdict(
        category: 'DATA',
        confidence: 0.95,
        suggestedTags: ['json', 'data'],
      );
    }

    // Code detection (source code patterns)
    if (_isCode(trimmed)) {
      return TriageVerdict(
        category: 'CODE',
        confidence: 0.90,
        suggestedTags: ['code', _detectLanguage(trimmed)],
      );
    }

    // OTP / transient detection
    if (_isOtp(trimmed)) {
      return const TriageVerdict(
        category: 'TRANSIENT',
        confidence: 0.95,
        isTransient: true,
        reason: 'Looks like a one-time code',
      );
    }

    // Secret detection
    if (_isLikelySecret(trimmed)) {
      return const TriageVerdict(
        category: 'CREDENTIAL',
        confidence: 0.90,
        suggestedTags: ['secret', 'sensitive'],
        reason: 'Looks like a credential or API key',
      );
    }

    // Email detection
    if (_isEmail(trimmed)) {
      return const TriageVerdict(
        category: 'PROSE',
        confidence: 0.85,
        suggestedTags: ['email'],
      );
    }

    // Source-app aware classification
    if (sourceApp != null && sourceApp.isNotEmpty) {
      final appLower = sourceApp.toLowerCase();
      if (appLower.contains('terminal') ||
          appLower.contains('iterm') ||
          appLower.contains('cmux') ||
          appLower.contains('alacritty') ||
          appLower.contains('warp')) {
        return const TriageVerdict(
          category: 'CODE',
          confidence: 0.70,
          suggestedTags: ['terminal', 'bash'],
          reason: 'Copied from terminal',
        );
      }
      if (appLower.contains('vs code') ||
          appLower.contains('visual studio') ||
          appLower.contains('cursor') ||
          appLower.contains('xcode') ||
          appLower.contains('intellij') ||
          appLower.contains('emacs') ||
          appLower.contains('vim')) {
        return const TriageVerdict(
          category: 'CODE',
          confidence: 0.80,
          suggestedTags: ['editor', 'code'],
          reason: 'Copied from code editor',
        );
      }
      if (appLower.contains('finder') ||
          appLower.contains('explorer')) {
        return const TriageVerdict(
          category: 'FILES',
          confidence: 0.80,
          suggestedTags: ['files'],
          reason: 'Copied from file manager',
        );
      }
      if (appLower.contains('chrome') ||
          appLower.contains('safari') ||
          appLower.contains('firefox') ||
          appLower.contains('brave') ||
          appLower.contains('edge')) {
        return const TriageVerdict(
          category: 'PROSE',
          confidence: 0.65,
          suggestedTags: ['web'],
          reason: 'Copied from browser',
        );
      }
    }

    // Fallback: short text = PROSE, long text = PROSE
    return TriageVerdict(
      category: trimmed.length > 200 ? 'PROSE' : 'MISC',
      confidence: 0.50,
      suggestedTags: [],
      reason: 'No strong pattern match',
    );
  }

  /// Tier 1: S1 Gateway classification (10-200ms, local ONNX or remote S1 daemon)
  Future<TriageVerdict?> classifyWithS1({
    required String content,
    String? endpoint,
    String? model,
    String? apiKey,
    String? sourceApp,
  }) async {
    final effectiveEndpoint = (endpoint != null && endpoint.trim().isNotEmpty)
        ? endpoint.trim()
        : defaultS1Endpoint;

    try {
      final uri = Uri.parse(effectiveEndpoint);
      final isDecideRoute = uri.path.endsWith('/v1/decide') || uri.path.endsWith('/decide');

      final headers = <String, String>{
        'Content-Type': 'application/json',
        if (apiKey != null && apiKey.isNotEmpty)
          'Authorization': 'Bearer $apiKey',
      };

      final body = isDecideRoute
          ? jsonEncode({
              if (model != null && model.isNotEmpty) 'model': model,
              'state': content.length > 2000 ? content.substring(0, 2000) : content,
              'choices': [
                'CODE',
                'URL',
                'DATA',
                'CREDENTIAL',
                'PROSE',
                'TRANSIENT',
                'MISC',
              ],
            })
          : jsonEncode({
              if (model != null && model.isNotEmpty) 'model': model,
              'state': content.length > 2000 ? content.substring(0, 2000) : content,
              'questions': [
                {
                  'id': 'category',
                  'type': 'choice',
                  'prompt': 'What is the primary category of this clipboard content?',
                  'options': {
                    'CODE': 'Source code, scripts, or technical snippets',
                    'URL': 'A web link or URL',
                    'DATA': 'Structured data (JSON, XML, YAML, CSV)',
                    'CREDENTIAL': 'A password, API key, token, or secret',
                    'PROSE': 'Natural language text, notes, or documents',
                    'TRANSIENT': 'A one-time code, session ID, or temporary value',
                    'MISC': 'Does not fit any other category',
                  },
                },
                if (sourceApp != null && sourceApp.isNotEmpty)
                  {
                    'id': 'source_context',
                    'type': 'choice',
                    'prompt':
                        'Given this was copied from "$sourceApp", what is the likely context?',
                    'options': {
                      'WORK': 'Related to work or project development',
                      'PERSONAL': 'Personal or general use',
                      'REFERENCE': 'Reference material for later use',
                    },
                  },
              ],
            });

      final response = await DiagnosticsService.instance.trackRequest(
        'POST',
        uri,
        note: 's1 triage',
        send: () => http
            .post(uri, headers: headers, body: body)
            .timeout(const Duration(milliseconds: 1500)),
      );

      if (response.statusCode != 200) return null;

      final data = jsonDecode(response.body) as Map<String, dynamic>;

      String? category;
      double confidence = 0.85;

      if (isDecideRoute) {
        final result = data['result'];
        if (result is String) category = result.toUpperCase();
        if (data['probabilities'] is Map) {
          final probs = data['probabilities'] as Map;
          if (probs[category] is num) {
            confidence = (probs[category] as num).toDouble();
          }
        }
      } else {
        final answers = data['answers'] as Map<String, dynamic>?;
        if (answers != null) {
          final categoryAnswer = answers['category'] as Map<String, dynamic>?;
          category = (categoryAnswer?['choice'] ?? 'MISC') as String?;
          if (categoryAnswer?['confidence'] is num) {
            confidence = (categoryAnswer!['confidence'] as num).toDouble();
          }
        }
      }

      if (category == null || category.isEmpty) return null;
      category = category.toUpperCase().trim();

      final tags = <String>[];
      if (category == 'CODE') tags.addAll(['code']);
      if (category == 'URL') tags.add('link');
      if (category == 'DATA') tags.add('data');
      if (category == 'CREDENTIAL') tags.addAll(['secret', 'sensitive']);
      if (category == 'TRANSIENT') tags.add('transient');

      return TriageVerdict(
        category: category,
        confidence: confidence,
        suggestedTags: tags,
        isTransient: category == 'TRANSIENT',
        reason: 'S1 Gateway ($effectiveEndpoint)',
      );
    } catch (_) {
      // S1 Gateway unavailable or timed out - fall back cleanly
      return null;
    }
  }

  /// Backward-compatible alias for existing call sites / tests
  Future<TriageVerdict?> classifyWithJev(
    String content, {
    String? sourceApp,
    String? apiKey,
    String? endpoint,
    String? model,
  }) =>
      classifyWithS1(
        content: content,
        endpoint: endpoint,
        model: model,
        apiKey: apiKey,
        sourceApp: sourceApp,
      );

  /// Combined triage: Tier 0 first (0ms, local), Tier 1 S1-Gateway if confidence is low or enabled
  Future<TriageVerdict> triage(
    String content, {
    String? sourceApp,
    bool enableS1 = false,
    String? s1Endpoint,
    String? s1Model,
    String? s1ApiKey,
  }) async {
    final tier0 = classifyTier0(content, sourceApp: sourceApp);

    // PRIVACY INVARIANT: Credentials (API keys, passwords) and transient OTP codes
    // must NEVER be sent over the network to any S1 gateway or external classifier.
    if (tier0.category == 'CREDENTIAL' || tier0.isTransient) {
      return tier0;
    }

    // Deterministic certainty: High-confidence structural matches (valid URL, valid JSON)
    // already have mathematical ground truth locally (>= 0.95); no remote classifier needed.
    if (tier0.confidence >= 0.95) return tier0;

    // Use S1 Gateway for ambiguous/unstructured text when enabled and configured
    if (enableS1 && s1Endpoint != null && s1Endpoint.isNotEmpty) {
      final s1 = await classifyWithS1(
        content: content,
        endpoint: s1Endpoint,
        model: s1Model,
        apiKey: s1ApiKey,
        sourceApp: sourceApp,
      );
      if (s1 != null && s1.confidence >= tier0.confidence) {
        return s1;
      }
    }

    return tier0;
  }

  // --- Tier 0 Pattern Matchers ---

  bool _isUrl(String text) {
    if (text.length > 500) return false;
    return RegExp(r'^https?://\S+$', caseSensitive: false).hasMatch(text) ||
        RegExp(r'^www\.\S+$', caseSensitive: false).hasMatch(text);
  }

  bool _isJson(String text) {
    if (text.isEmpty || text.length > 10000) return false;
    try {
      final decoded = jsonDecode(text);
      return decoded is Map || decoded is List;
    } catch (_) {
      return false;
    }
  }

  bool _isCode(String text) {
    if (text.length > 50000) return false;
    final codePatterns = [
      RegExp(r'\b(function|const|let|var|import|export|def|class|struct|fn|pub|void|int|string|bool)\b'),
      RegExp(r'[{};]\s*$'),
      RegExp(r'(#include|<html|<div|<!DOCTYPE|SELECT\s+\*|INSERT INTO|CREATE TABLE)'),
      RegExp(r'\b(git |npm |pip |cargo |flutter |dart )\w+'),
      RegExp(r'\b(def |return |print\(|elif |self\.|if __name__)'),
      RegExp(r'(=>|===|!==|&&|\|\|)\s*'),
    ];
    final matches =
        codePatterns.where((p) => p.hasMatch(text)).length;
    return matches >= 2;
  }

  String _detectLanguage(String text) {
    if (RegExp(r'\b(def |import |print\(|elif |self\.)\b').hasMatch(text)) {
      return 'python';
    }
    if (RegExp(r'\b(function |const |let |=>|===)\b').hasMatch(text)) {
      return 'javascript';
    }
    if (RegExp(r'\b(fn |struct |impl |let mut)\b').hasMatch(text)) {
      return 'rust';
    }
    if (RegExp(r'\b(class |void |public |private |static)\b').hasMatch(text)) {
      return 'java';
    }
    if (RegExp(r'\b(SELECT |INSERT |CREATE TABLE|UPDATE |DELETE FROM|FROM)\b',
            caseSensitive: true)
        .hasMatch(text) &&
        RegExp(r'\b(FROM|WHERE|SELECT|INSERT|UPDATE|DELETE|CREATE|TABLE)\b')
            .hasMatch(text)) {
      return 'sql';
    }
    if (RegExp(r'\b(curl |wget |git |npm |pip |cargo |flutter )\b').hasMatch(text)) {
      return 'bash';
    }
    return 'code';
  }

  bool _isOtp(String text) {
    if (text.length > 20) return false;
    return RegExp(r'^\d{4,8}$').hasMatch(text);
  }

  bool _isLikelySecret(String text) {
    final secretPatterns = [
      RegExp(r'sk-[a-zA-Z0-9]{20,}'), // OpenAI
      RegExp(r'ghp_[a-zA-Z0-9]{36}'), // GitHub PAT
      RegExp(r'AKIA[A-Z0-9]{16}'), // AWS Access Key
      RegExp(r'xox[baprs]-[a-zA-Z0-9-]{10,}'), // Slack
      RegExp(r'Bearer\s+[a-zA-Z0-9\-._~+/]+=*'), // Bearer token
      RegExp(r'-----BEGIN (RSA|EC|DSA|OPENSSH) PRIVATE KEY-----'), // Private key
    ];
    return secretPatterns.any((p) => p.hasMatch(text));
  }

  bool _isEmail(String text) {
    if (text.length > 500) return false;
    return RegExp(r'^[\w.+-]+@[\w-]+\.[\w.]+$', caseSensitive: false)
        .hasMatch(text.trim());
  }
}
