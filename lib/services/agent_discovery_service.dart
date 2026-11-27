import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../utils/model_capabilities.dart';
import 'diagnostics_service.dart';

enum AgentType {
  localServer,
  installedCli,
  cloudProvider,
}

class DiscoveredAgent {
  final String id;
  final String name;
  final String description;
  final AgentType type;
  final String? baseUrl;
  final bool isRunning;
  final bool isInstalled;
  final List<String> availableModels;
  final String? authType; // 'none', 'bearer_optional', 'bearer_required'
  final String iconKey; // 'ollama', 'lmstudio', 'omniroute', 'vllm', 'claude', 'cursor', 'codex', 'openai'

  bool get isServer => type == AgentType.localServer;
  bool get isEnvironment => type == AgentType.installedCli;

  const DiscoveredAgent({
    required this.id,
    required this.name,
    required this.description,
    required this.type,
    this.baseUrl,
    this.isRunning = false,
    this.isInstalled = false,
    this.availableModels = const [],
    this.authType,
    this.iconKey = 'robot',
  });

  DiscoveredAgent copyWith({
    bool? isRunning,
    bool? isInstalled,
    List<String>? availableModels,
  }) {
    return DiscoveredAgent(
      id: id,
      name: name,
      description: description,
      type: type,
      baseUrl: baseUrl,
      isRunning: isRunning ?? this.isRunning,
      isInstalled: isInstalled ?? this.isInstalled,
      availableModels: availableModels ?? this.availableModels,
      authType: authType,
      iconKey: iconKey,
    );
  }
}

class AgentDiscoveryService {
  static final AgentDiscoveryService instance = AgentDiscoveryService._();
  AgentDiscoveryService._();

  /// Scans for local AI servers and installed agent environments
  Future<List<DiscoveredAgent>> scanAll() async {
    final results = await Future.wait([
      _probeOllama(),
      _probeLMStudio(),
      _probeOmniRoute(),
      _probeVLLM(),
      _probeLocalAI(),
      _detectClaude(),
      _detectCursor(),
      _detectCodex(),
      _detectFlomaster(),
    ]);

    // Return all discovered items (filter out those neither running nor installed)
    return results.where((agent) => agent.isRunning || agent.isInstalled).toList();
  }

  /// GET a discovery endpoint with diagnostics attached.
  ///
  /// Probes are `soft`: "Ollama isn't running" is a perfectly normal outcome,
  /// so the exchange shows up in the Network tab but never counts as a failure
  /// or writes an error log.
  Future<http.Response> _probe(
    String url, {
    Duration timeout = const Duration(milliseconds: 1500),
  }) {
    final uri = Uri.parse(url);
    return DiagnosticsService.instance.trackRequest(
      'GET',
      uri,
      note: 'discovery probe',
      timeout: timeout,
      soft: true,
      send: () => http.get(uri),
    );
  }

  /// Probe Ollama at 127.0.0.1:11434
  Future<DiscoveredAgent> _probeOllama() async {
    bool isRunning = false;
    bool isInstalled = _checkCliExists('ollama') ||
        File('/usr/local/bin/ollama').existsSync() ||
        File('/opt/homebrew/bin/ollama').existsSync();
    List<String> models = [];

    try {
      final res = await _probe('http://127.0.0.1:11434/api/tags',
          timeout: const Duration(milliseconds: 1500));
      if (res.statusCode == 200) {
        isRunning = true;
        isInstalled = true;
        final data = jsonDecode(res.body);
        if (data is Map && data['models'] is List) {
          for (final m in data['models']) {
            if (m is Map && m['name'] != null) {
              models.add(m['name'].toString());
            }
          }
        }
      }
    } catch (_) {
      // Not running or timed out
    }

    return DiscoveredAgent(
      id: 'ollama',
      name: 'Ollama',
      description: isRunning
          ? 'Active on port 11434 with ${models.length} model(s)'
          : (isInstalled ? 'Installed CLI (server not running)' : 'Local LLM runner'),
      type: AgentType.localServer,
      baseUrl: 'http://127.0.0.1:11434/v1',
      isRunning: isRunning,
      isInstalled: isInstalled,
      availableModels: models,
      authType: 'none',
      iconKey: 'ollama',
    );
  }

  /// Probe LM Studio at 127.0.0.1:1234
  Future<DiscoveredAgent> _probeLMStudio() async {
    bool isRunning = false;
    List<String> models = [];

    try {
      final res = await _probe('http://127.0.0.1:1234/v1/models',
          timeout: const Duration(milliseconds: 1500));
      if (res.statusCode == 200) {
        isRunning = true;
        final data = jsonDecode(res.body);
        if (data is Map && data['data'] is List) {
          for (final m in data['data']) {
            if (m is Map && m['id'] != null) {
              models.add(m['id'].toString());
            }
          }
        }
      }
    } catch (_) {
      // Not running
    }

    final home = Platform.environment['HOME'] ?? '';
    final isInstalled = isRunning ||
        Directory('$home/.cache/lm-studio').existsSync() ||
        Directory('/Applications/LM Studio.app').existsSync();

    return DiscoveredAgent(
      id: 'lmstudio',
      name: 'LM Studio',
      description: isRunning
          ? 'Active on port 1234 with ${models.length} model(s)'
          : (isInstalled ? 'LM Studio App installed' : 'Local LLM GUI & Server'),
      type: AgentType.localServer,
      baseUrl: 'http://127.0.0.1:1234/v1',
      isRunning: isRunning,
      isInstalled: isInstalled,
      availableModels: models,
      authType: 'none',
      iconKey: 'lmstudio',
    );
  }

  /// Probe OmniRoute at 127.0.0.1:20128
  Future<DiscoveredAgent> _probeOmniRoute() async {
    bool isRunning = false;
    try {
      final res = await _probe('http://127.0.0.1:20128/v1/models',
          timeout: const Duration(milliseconds: 1500));
      // OmniRoute returns 401/403 or 200 when alive
      if (res.statusCode == 200 || res.statusCode == 401 || res.statusCode == 403) {
        isRunning = true;
      }
    } catch (_) {
      // Not running
    }

    final home = Platform.environment['HOME'] ?? '';
    final isInstalled = isRunning ||
        Directory('$home/.omniroute').existsSync() ||
        Directory('$home/.flomaster').existsSync();

    return DiscoveredAgent(
      id: 'omniroute',
      name: 'OmniRoute Gateway',
      description: isRunning
          ? 'Active on port 20128 (unified multi-agent router)'
          : 'Unified AI router for local & cloud models',
      type: AgentType.localServer,
      baseUrl: 'http://127.0.0.1:20128/v1',
      isRunning: isRunning,
      isInstalled: isInstalled,
      authType: 'bearer_optional',
      iconKey: 'omniroute',
    );
  }

  /// Probe local vLLM on port 8000
  Future<DiscoveredAgent> _probeVLLM() async {
    bool isRunning = false;
    List<String> models = [];
    try {
      final res = await _probe('http://127.0.0.1:8000/v1/models',
          timeout: const Duration(milliseconds: 1200));
      if (res.statusCode == 200) {
        isRunning = true;
        final data = jsonDecode(res.body);
        if (data is Map && data['data'] is List) {
          for (final m in data['data']) {
            if (m is Map && m['id'] != null) {
              models.add(m['id'].toString());
            }
          }
        }
      }
    } catch (_) {}

    return DiscoveredAgent(
      id: 'vllm',
      name: 'vLLM Local Server',
      description: isRunning
          ? 'Active on port 8000 with ${models.length} model(s)'
          : 'High-throughput LLM serving engine',
      type: AgentType.localServer,
      baseUrl: 'http://127.0.0.1:8000/v1',
      isRunning: isRunning,
      isInstalled: isRunning,
      availableModels: models,
      authType: 'bearer_optional',
      iconKey: 'vllm',
    );
  }

  /// Probe LocalAI on port 8080
  Future<DiscoveredAgent> _probeLocalAI() async {
    bool isRunning = false;
    List<String> models = [];
    try {
      final res = await _probe('http://127.0.0.1:8080/v1/models',
          timeout: const Duration(milliseconds: 1200));
      if (res.statusCode == 200) {
        isRunning = true;
        final data = jsonDecode(res.body);
        if (data is Map && data['data'] is List) {
          for (final m in data['data']) {
            if (m is Map && m['id'] != null) {
              models.add(m['id'].toString());
            }
          }
        }
      }
    } catch (_) {}

    return DiscoveredAgent(
      id: 'localai',
      name: 'LocalAI',
      description: isRunning ? 'Active on port 8080' : 'Local OpenAI drop-in replacement',
      type: AgentType.localServer,
      baseUrl: 'http://127.0.0.1:8080/v1',
      isRunning: isRunning,
      isInstalled: isRunning,
      availableModels: models,
      authType: 'bearer_optional',
      iconKey: 'robot',
    );
  }

  /// Detect Claude CLI and configuration
  Future<DiscoveredAgent> _detectClaude() async {
    final home = Platform.environment['HOME'] ?? '';
    final hasDir = Directory('$home/.claude').existsSync();
    final hasCli = _checkCliExists('claude');

    return DiscoveredAgent(
      id: 'claude',
      name: 'Claude Agent / CLI',
      description: hasDir || hasCli
          ? 'Installed environment detected (~/.claude)'
          : 'Anthropic Claude environment',
      type: AgentType.installedCli,
      isInstalled: hasDir || hasCli,
      iconKey: 'claude',
    );
  }

  /// Detect Cursor IDE and configuration
  Future<DiscoveredAgent> _detectCursor() async {
    final home = Platform.environment['HOME'] ?? '';
    final hasDir = Directory('$home/.cursor').existsSync();
    final hasCli = _checkCliExists('cursor') ||
        File('$home/.local/bin/cursor').existsSync() ||
        Directory('/Applications/Cursor.app').existsSync();

    return DiscoveredAgent(
      id: 'cursor',
      name: 'Cursor Agent',
      description: hasDir || hasCli
          ? 'Installed environment detected (~/.cursor)'
          : 'Cursor AI development environment',
      type: AgentType.installedCli,
      isInstalled: hasDir || hasCli,
      iconKey: 'cursor',
    );
  }

  /// Detect Codex CLI and configuration
  Future<DiscoveredAgent> _detectCodex() async {
    final home = Platform.environment['HOME'] ?? '';
    final hasDir = Directory('$home/.codex').existsSync();
    final hasCli = _checkCliExists('codex');

    return DiscoveredAgent(
      id: 'codex',
      name: 'Codex Agent / CLI',
      description: hasDir || hasCli
          ? 'Installed environment detected (~/.codex)'
          : 'OpenAI Codex agent environment',
      type: AgentType.installedCli,
      isInstalled: hasDir || hasCli,
      iconKey: 'codex',
    );
  }

  /// Detect Flomaster / Antigravity environment
  Future<DiscoveredAgent> _detectFlomaster() async {
    final home = Platform.environment['HOME'] ?? '';
    final hasDir = Directory('$home/.flomaster').existsSync();
    final hasCli = _checkCliExists('flomaster');

    return DiscoveredAgent(
      id: 'flomaster',
      name: 'Flomaster / Antigravity',
      description: hasDir || hasCli
          ? 'Installed environment detected (~/.flomaster)'
          : 'Flomaster proactive coding agent',
      type: AgentType.installedCli,
      isInstalled: hasDir || hasCli,
      iconKey: 'flomaster',
    );
  }

  /// Query models from any OpenAI-compatible or Ollama endpoint.
  ///
  /// Never throws: every failure path is reported back in
  /// [FetchModelsResult.error] so the settings UI can show exactly what went
  /// wrong. Previously failures were swallowed by `debugPrint`, which is why
  /// a wrong base URL produced no visible error at all.
  Future<FetchModelsResult> fetchModelsFromEndpoint(
    String baseUrl, {
    String? apiKey,
  }) async {
    final stopwatch = Stopwatch()..start();
    final sanitizedBase = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (apiKey != null && apiKey.trim().isNotEmpty)
        'Authorization': 'Bearer ${apiKey.trim()}',
    };
    final failures = <String>[];

    // ── 1. Standard OpenAI-style /v1/models ─────────────────────────────────
    final openAiUri = Uri.tryParse(sanitizedBase.endsWith('/models')
        ? sanitizedBase
        : (sanitizedBase.endsWith('/v1')
            ? '$sanitizedBase/models'
            : '$sanitizedBase/v1/models'));

    if (openAiUri == null || !openAiUri.hasScheme) {
      failures.add(
          'Invalid base URL "$sanitizedBase" — expected e.g. http://host:20590/v1');
    } else {
      try {
        final res = await DiagnosticsService.instance.trackRequest(
          'GET',
          openAiUri,
          note: 'models fetch (OpenAI-compatible)',
          send: () => http.get(openAiUri, headers: headers),
        );

        if (res.statusCode == 200) {
          final parsed = await _parseModelsPayload(res.body);
          final models = parsed.models;
          if (models.isNotEmpty) {
            stopwatch.stop();
            DiagnosticsService.instance.info(
              'models',
              'Fetched ${models.length} models from $openAiUri '
              'in ${stopwatch.elapsedMilliseconds}ms',
            );
            return FetchModelsResult(
              models: models,
              capabilities: parsed.capabilities,
              ok: true,
              source: 'openai',
              elapsedMs: stopwatch.elapsedMilliseconds,
              statusCode: res.statusCode,
              url: openAiUri.toString(),
            );
          }
          failures.add(
              'GET $openAiUri → HTTP 200 but the response contained no models');
        } else {
          failures.add(
              'GET $openAiUri → HTTP ${res.statusCode} ${res.reasonPhrase ?? ''}'
              '${_bodySnippet(res.body)}');
        }
      } catch (e) {
        failures.add('GET $openAiUri → ${_describe(e)}');
      }
    }

    // ── 2. Ollama native /api/tags fallback ─────────────────────────────────
    try {
      final parsedBase = Uri.parse(sanitizedBase);
      if (parsedBase.hasScheme && parsedBase.host.isNotEmpty) {
        final origin = '${parsedBase.scheme}://${parsedBase.host}'
            '${parsedBase.port == 0 ? '' : ':${parsedBase.port}'}';
        final tagsUri = Uri.parse('$origin/api/tags');

        final res = await DiagnosticsService.instance.trackRequest(
          'GET',
          tagsUri,
          note: 'models fetch (Ollama native)',
          send: () => http.get(tagsUri),
        );

        if (res.statusCode == 200) {
          final data = jsonDecode(res.body);
          final models = <String>[];
          if (data is Map && data['models'] is List) {
            for (final item in data['models']) {
              if (item is Map && item['name'] != null) {
                models.add(item['name'].toString());
              }
            }
          }
          if (models.isNotEmpty) {
            stopwatch.stop();
            return FetchModelsResult(
              models: models..sort(),
              capabilities: {
                for (final id in models) id: ModelCapabilities.infer(id).toList()
              },
              ok: true,
              source: 'ollama',
              elapsedMs: stopwatch.elapsedMilliseconds,
              statusCode: res.statusCode,
              url: tagsUri.toString(),
            );
          }
          failures.add(
              'GET $tagsUri → HTTP 200 but the response contained no models');
        } else {
          failures.add(
              'GET $tagsUri → HTTP ${res.statusCode} ${res.reasonPhrase ?? ''}'
              '${_bodySnippet(res.body)}');
        }
      }
    } catch (e) {
      failures.add('Ollama native probe failed → ${_describe(e)}');
    }

    stopwatch.stop();
    final error = failures.join('\n');
    DiagnosticsService.instance.error(
      'models',
      'Model fetch failed for "$sanitizedBase"',
      error: error,
    );
    return FetchModelsResult(
      models: const [],
      capabilities: const {},
      ok: false,
      source: 'none',
      elapsedMs: stopwatch.elapsedMilliseconds,
      error: error,
      url: sanitizedBase,
    );
  }

  /// Decodes a `/v1/models` body. Large payloads (gateways such as goflow
  /// return thousands of entries with rich metadata) are decoded off the UI
  /// isolate so the app does not freeze while fetching.
  Future<_ParsedModels> _parseModelsPayload(String body) async {
    final Map<String, Object> raw = body.length > 500 * 1024
        ? await compute(parseModelsPayload, body)
        : parseModelsPayload(body);
    return _ParsedModels(
      models: (raw['ids'] as List).cast<String>(),
      capabilities: (raw['caps'] as Map)
          .map((k, v) => MapEntry(k as String, List<String>.from(v as List))),
    );
  }

  static String _bodySnippet(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return '';
    return ': ${trimmed.length > 220 ? '${trimmed.substring(0, 220)}…' : trimmed}';
  }

  static String _describe(Object error) {
    if (error is http.ClientException) {
      return 'connection failed — ${error.message} (${error.uri ?? 'no URI'})';
    }
    if (error is SocketException) {
      return 'network unreachable — ${error.message}';
    }
    if (error is TimeoutException) {
      return 'timed out after ${error.duration?.inSeconds ?? '?'}s';
    }
    if (error is FormatException) {
      return 'response was not valid JSON (${error.message})';
    }
    return error.toString();
  }

  bool _checkCliExists(String command) {
    try {
      final res = Process.runSync('which', [command]);
      return res.exitCode == 0 && (res.stdout as String).trim().isNotEmpty;
    } catch (_) {
      return false;
    }
  }
}

/// Outcome of querying an endpoint for its model list.
///
/// Carries either a successful list or a human-readable failure report —
/// never both, never neither: an empty list with [ok] == false and a populated
/// [error] is how "your URL is wrong" reaches the UI.
class FetchModelsResult {
  const FetchModelsResult({
    required this.models,
    required this.capabilities,
    required this.ok,
    required this.source,
    required this.elapsedMs,
    this.error,
    this.statusCode,
    this.url,
  });

  final List<String> models;

  /// model id → capability tokens (text, vision, ...).
  final Map<String, List<String>> capabilities;

  final bool ok;

  /// Which probe produced the list: 'openai', 'ollama' or 'none'.
  final String source;

  final int elapsedMs;
  final String? error;
  final int? statusCode;
  final String? url;

  bool get isEmpty => models.isEmpty;
}

class _ParsedModels {
  const _ParsedModels({required this.models, required this.capabilities});
  final List<String> models;
  final Map<String, List<String>> capabilities;
}

/// Top-level decoder for an OpenAI-compatible `/v1/models` body.
///
/// Runs unchanged on the UI isolate for small payloads and inside a background
/// isolate (via `compute`) when a gateway returns thousands of entries.
Map<String, Object> parseModelsPayload(String body) {
  final ids = <String>[];
  final caps = <String, List<String>>{};

  final data = jsonDecode(body);
  if (data is Map && data['data'] is List) {
    for (final item in data['data']) {
      if (item is Map && item['id'] != null) {
        final id = item['id'].toString();
        ids.add(id);
        final Map<String, dynamic>? entry =
            item is Map<String, dynamic> ? item : null;
        caps[id] = ModelCapabilities.infer(id, entry).toList();
      }
    }
  }

  return {'ids': ids, 'caps': caps};
}
