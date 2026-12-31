import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import '../services/agent_discovery_service.dart';
import '../services/diagnostics_service.dart';
import '../services/pocketbase_service.dart';
import '../utils/ai_constants.dart';
import '../utils/model_capabilities.dart';

/// Configuration for a single AI prompt
class PromptConfig {
  String name;
  bool enabled;
  String prompt;
  String responseType; // "string", "array", "number", "object"
  bool mainDisplay; // Whether to show this prompt in the main clip card view

  PromptConfig({
    required this.name,
    this.enabled = true,
    required this.prompt,
    this.responseType = "string",
    this.mainDisplay = false,
  });

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'prompt': prompt,
        'responseType': responseType,
        'mainDisplay': mainDisplay,
      };

  factory PromptConfig.fromJson(String name, Map<String, dynamic> json) {
    final mainDisplayValue = json['mainDisplay'];
    final mainDisplay = mainDisplayValue is bool ? mainDisplayValue : false;

    return PromptConfig(
      name: name,
      enabled:
          (json['enabled'] ?? true) is bool ? json['enabled'] as bool : true,
      prompt: json['prompt'] ?? '',
      responseType: json['responseType'] ?? 'string',
      mainDisplay: mainDisplay,
    );
  }
}

/// Available AI models
class AIModel {
  final String id;
  final String name;
  final bool supportsImages;
  final bool isFree;

  const AIModel({
    required this.id,
    required this.name,
    this.supportsImages = false,
    this.isFree = false,
  });
}

class SettingsProvider with ChangeNotifier {
  final PocketBaseService _pocketBaseService;

  // AI Configuration
  bool _aiEnabled = true;
  String _aiProvider = AIConstants.defaultProvider; // 'openrouter', 'ollama', 'lmstudio', 'omniroute', 'openai', 'custom'
  String _aiBaseUrl = '';
  String _aiApiKey = '';
  String _selectedModel = AIConstants.defaultModel;

  /// Optional fallback model: used automatically when the primary model
  /// fails (network error, model unavailable, rate limit). Empty = disabled.
  String _fallbackModel = '';

  /// Reasoning effort for chat completions: off | low | medium | high.
  /// Default "low" keeps reasoning-capable models from burning tokens.
  String _reasoningEffort = 'low';

  // Category-specific overrides
  String _aiSystemPrompt = '';
  String _aiCodeModel = '';
  String _aiCodePrompt = '';
  String _aiImageModel = '';
  String _aiImagePrompt = '';
  String _aiUrlModel = '';
  String _aiUrlPrompt = '';

  // Embeddings & Vector Search
  bool _embeddingEnabled = true;
  String _embeddingBaseUrl = 'http://127.0.0.1:11434/v1';
  String _embeddingModel = 'BAAI/bge-m3';
  String _embeddingApiKey = '';

  // Reranking
  bool _rerankEnabled = false;
  String _rerankEndpoint = 'http://127.0.0.1:11434/v1/rerank';
  String _rerankModel = 'BAAI/bge-reranker-v2-m3';
  String _rerankApiKey = '';

  // S1 Fast Decision / Classifier Gateway
  bool _s1Enabled = false;
  String _s1Endpoint = 'http://127.0.0.1:8299/v1/systemone';
  String _s1Model = 'default';
  String _s1ApiKey = '';

  // Dynamic AI Prompts
  Map<String, PromptConfig> _prompts = {};
  static const Set<String> _blockedPromptKeys = {
    'rating',
    'quality_score',
    'labels',
    'main_idea',
    'recommendation',
    'rating_explanation',
  };

  // Discovered agents & dynamic models
  List<DiscoveredAgent> _discoveredAgents = [];
  bool _isScanningAgents = false;
  List<String> _customFetchedModels = [];

  // Model fetch state (surfaced in the AI pane — a failed fetch must never be
  // silent again)
  bool _isFetchingModels = false;
  String? _fetchModelsError;
  String? _fetchModelsInfo;
  DateTime? _lastModelsFetchAt;

  /// model id → capability tokens returned by the endpoint.
  Map<String, List<String>> _modelCapabilities = {};

  // Recents & favorites (persisted in app_settings)
  static const int _maxRecents = 10;
  static const String _favoritesKey = 'ai_favorite_models';
  static const String _recentModelsKey = 'ai_recent_models';
  static const String _recentProvidersKey = 'ai_recent_providers';
  List<String> _favoriteModels = [];
  List<String> _recentModels = [];
  List<String> _recentProviders = [];

  // Loading state
  bool _isLoading = false;
  String? _error;

  // Available models - loaded from PocketBase collection
  static List<AIModel>? _cachedModels;
  static PocketBaseService? _serviceForModels;

  /// Load AI models from PocketBase collection
  static Future<List<AIModel>> loadAvailableModels(
      PocketBaseService service) async {
    if (_cachedModels != null && _serviceForModels == service) {
      return _cachedModels!;
    }

    _serviceForModels = service;

    try {
      final modelsData = await service.getAIModels();
      final List<AIModel> allModels = modelsData.map((modelData) {
        return AIModel(
          id: modelData['id'] as String,
          name: modelData['name'] as String,
          supportsImages: modelData['supportsImages'] as bool? ?? false,
          isFree: modelData['isFree'] as bool? ?? false,
        );
      }).toList();

      _cachedModels = allModels;
      return allModels;
    } catch (e) {
      debugPrint('Warning: Failed to load AI models from PocketBase: $e');
      _cachedModels = [];
      return _cachedModels!;
    }
  }

  static void clearModelCache() {
    _cachedModels = null;
    _serviceForModels = null;
  }

  static List<AIModel> get availableModels {
    final models = _cachedModels ?? [];
    final unique = <String, AIModel>{};
    for (final model in models) {
      unique[model.id] = model;
    }
    return unique.values.toList();
  }

  SettingsProvider(this._pocketBaseService);

  // ────────────────────────── Getters ──────────────────────────

  bool get aiEnabled => _aiEnabled;
  String get aiProvider => _aiProvider;
  String get aiBaseUrl => _aiBaseUrl;
  String get aiApiKey => _aiApiKey;
  String get openRouterApiKey => _aiApiKey;
  String get selectedModel => _selectedModel;
  String get fallbackModel => _fallbackModel;
  String get reasoningEffort => _reasoningEffort;

  String get aiSystemPrompt => _aiSystemPrompt;
  String get aiCodeModel => _aiCodeModel;
  String get aiCodePrompt => _aiCodePrompt;
  String get aiImageModel => _aiImageModel;
  String get aiImagePrompt => _aiImagePrompt;
  String get aiUrlModel => _aiUrlModel;
  String get aiUrlPrompt => _aiUrlPrompt;

  bool get embeddingEnabled => _embeddingEnabled;
  String get embeddingBaseUrl => _embeddingBaseUrl;
  String get embeddingModel => _embeddingModel;
  String get embeddingApiKey => _embeddingApiKey;

  bool get rerankEnabled => _rerankEnabled;
  String get rerankEndpoint => _rerankEndpoint;
  String get rerankModel => _rerankModel;
  String get rerankApiKey => _rerankApiKey;

  bool get s1Enabled => _s1Enabled;
  String get s1Endpoint => _s1Endpoint;
  String get s1Model => _s1Model;
  String get s1ApiKey => _s1ApiKey;

  List<DiscoveredAgent> get discoveredAgents => _discoveredAgents;
  bool get isScanningAgents => _isScanningAgents;
  List<String> get customFetchedModels => _customFetchedModels;

  bool get isFetchingModels => _isFetchingModels;
  String? get fetchModelsError => _fetchModelsError;
  String? get fetchModelsInfo => _fetchModelsInfo;
  DateTime? get lastModelsFetchAt => _lastModelsFetchAt;

  List<String> get favoriteModels => List.unmodifiable(_favoriteModels);
  List<String> get recentModels => List.unmodifiable(_recentModels);
  List<String> get recentProviders => List.unmodifiable(_recentProviders);

  bool isFavoriteModel(String modelId) => _favoriteModels.contains(modelId);

  /// Base URL actually used for outbound AI requests. Falls back to the
  /// provider's default endpoint when the field is empty.
  String get effectiveBaseUrl {
    // Preset providers always resolve to their own endpoint, even if a stale
    // ai_base_url from a previous custom gateway is still on disk.
    final preset = _presetBaseUrls[_aiProvider];
    if (preset != null) return preset;
    if (_aiBaseUrl.trim().isNotEmpty) return _aiBaseUrl.trim();
    return _presetBaseUrls['openrouter'] ?? 'https://openrouter.ai/api/v1';
  }

  Map<String, PromptConfig> get prompts => Map.unmodifiable(_prompts);
  List<PromptConfig> get promptList => _prompts.values.toList();
  bool get isLoading => _isLoading;
  String? get error => _error;

  /// Returns true if an API key is present, or if using a local provider that doesn't require one
  bool get hasApiKey {
    if (_aiProvider == 'ollama' || _aiProvider == 'lmstudio') {
      return true;
    }
    return _aiApiKey.trim().isNotEmpty;
  }

  /// Combined list of available model IDs (PocketBase cached models + dynamically fetched models)
  List<String> get allAvailableModelIds {
    final ids = <String>{};
    for (final m in availableModels) {
      ids.add(m.id);
    }
    ids.addAll(_customFetchedModels);
    if (_selectedModel.isNotEmpty) {
      ids.add(_selectedModel);
    }
    return ids.toList();
  }

  // ────────────────────────── Load Settings ──────────────────────────

  Future<void> loadSettings() async {
    try {
      await _loadSettingsOnce();
    } catch (e) {
      // PocketBase may still be booting when this runs (app start races
      // server start). Retry once after a short delay before giving up;
      // otherwise the provider keeps in-code defaults for the whole session
      // and the model dropdown reads as "not selected" until next launch.
      await Future<void>.delayed(const Duration(seconds: 3));
      try {
        await _loadSettingsOnce();
      } catch (e2) {
        _error = e2.toString();
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> _loadSettingsOnce() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      if (_cachedModels == null) {
        await loadAvailableModels(_pocketBaseService);
      }

      final settings = await _pocketBaseService.getAppSettings();

      _aiEnabled = settings['ai_enabled'] ?? true;
      _aiProvider = settings['ai_provider'] ?? AIConstants.defaultProvider;
      _aiBaseUrl = settings['ai_base_url'] ?? '';
      _aiApiKey = settings['ai_api_key'] ?? settings['openrouter_api_key'] ?? '';
      // '' (empty string) must fall back to the default model too: the DB
      // seeds ai_model as "" and the ?? operator does not fire on empty
      // strings — the model dropdown then showed "no selection" on every
      // launch, which looked like the chosen model kept resetting.
      _selectedModel =
          (settings['ai_model'] as String?)?.trim().isNotEmpty == true
              ? settings['ai_model'] as String
              : AIConstants.defaultModel;
      _fallbackModel = (settings['ai_fallback_model'] as String?)?.trim() ?? '';
      final effort = (settings['ai_reasoning_effort'] as String?)?.trim().toLowerCase();
      _reasoningEffort =
          (effort == 'off' || effort == 'low' || effort == 'medium' || effort == 'high')
              ? effort!
              : 'low';
      // Self-heal: persist the resolved default so hooks (which read the DB
      // directly and fall back to gpt-4o-mini) see the same model as the UI.
      if ((settings['ai_model'] as String?)?.trim().isEmpty == true) {
        try {
          await _pocketBaseService
              .updateAppSetting('ai_model', _selectedModel);
        } catch (_) {
          // Non-fatal: UI still uses the resolved default for this session.
        }
      }

      // Category overrides
      _aiSystemPrompt = settings['ai_system_prompt'] ?? '';
      _aiCodeModel = settings['ai_code_model'] ?? '';
      _aiCodePrompt = settings['ai_code_prompt'] ?? '';
      _aiImageModel = settings['ai_image_model'] ?? '';
      _aiImagePrompt = settings['ai_image_prompt'] ?? '';
      _aiUrlModel = settings['ai_url_model'] ?? '';
      _aiUrlPrompt = settings['ai_url_prompt'] ?? '';

      // Embeddings & Vector Search
      _embeddingEnabled = settings['embedding_enabled'] as bool? ?? true;
      _embeddingBaseUrl = settings['embedding_base_url'] ?? 'http://127.0.0.1:11434/v1';
      _embeddingModel = settings['embedding_model'] ?? 'BAAI/bge-m3';
      _embeddingApiKey = settings['embedding_api_key'] ?? '';

      // Reranking
      _rerankEnabled = settings['rerank_enabled'] as bool? ?? false;
      _rerankEndpoint = settings['rerank_endpoint'] ?? 'http://127.0.0.1:11434/v1/rerank';
      _rerankModel = settings['rerank_model'] ?? 'BAAI/bge-reranker-v2-m3';
      _rerankApiKey = settings['rerank_api_key'] ?? '';

      // S1 Fast Decision / Classifier Gateway
      _s1Enabled = settings['s1_enabled'] as bool? ?? false;
      _s1Endpoint = settings['s1_endpoint'] ?? 'http://127.0.0.1:8299/v1/systemone';
      _s1Model = settings['s1_model'] ?? 'default';
      _s1ApiKey = settings['s1_api_key'] ?? '';

      // Recents & favorites — tolerate missing keys on fresh installs and
      // values saved by a newer/older build.
      _favoriteModels = _asStringList(settings[_favoritesKey]);
      _recentModels = _asStringList(settings[_recentModelsKey]);
      _recentProviders = _asStringList(settings[_recentProvidersKey]);

      // Seed capability badges from the PocketBase model catalog so the picker
      // shows something useful before the first endpoint fetch.
      _modelCapabilities = {
        for (final m in availableModels)
          m.id: ModelCapabilities.ordered(<String>{
            ...ModelCapabilities.infer(m.id),
            if (m.supportsImages) 'vision',
          }),
      };

      // Prompts
      final promptsJson = settings['ai_prompts'];
      if (promptsJson is Map) {
        _prompts = {};
        promptsJson.forEach((key, value) {
          if (value is Map<String, dynamic>) {
            if (_blockedPromptKeys.contains(key)) return;
            _prompts[key] = PromptConfig.fromJson(key, value);
          }
        });
      } else {
        _prompts = _getDefaultPrompts();
      }

      final defaults = _getDefaultPrompts();
      defaults.forEach((key, value) {
        _prompts.putIfAbsent(key, () => value);
      });
      _prompts.removeWhere((key, _) => _blockedPromptKeys.contains(key));

      _isLoading = false;
      notifyListeners();

      // Trigger non-blocking scan for local agents
      scanDiscoveredAgents();
    } catch (e) {
      _error = e.toString();
      _isLoading = false;
      notifyListeners();
    }
  }

  // ────────────────────────── Mutators ──────────────────────────

  Future<void> setAiEnabled(bool enabled) async {
    try {
      await _pocketBaseService.updateAppSetting('ai_enabled', enabled);
      _aiEnabled = enabled;
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  /// Base URL each preset provider owns. Switching to a preset always adopts
  /// its endpoint so a stale `ai_base_url` left over from a custom gateway can
  /// never route preset traffic to a dead host.
  static const Map<String, String> _presetBaseUrls = {
    'ollama': 'http://127.0.0.1:11434/v1',
    'lmstudio': 'http://127.0.0.1:1234/v1',
    'omniroute': 'http://127.0.0.1:20128/v1',
    'vllm': 'http://127.0.0.1:8000/v1',
    'openai': 'https://api.openai.com/v1',
    'openrouter': 'https://openrouter.ai/api/v1',
  };

  Future<void> setAiProvider(String provider, {String? defaultBaseUrl}) async {
    try {
      await _pocketBaseService.updateAppSetting('ai_provider', provider);
      _aiProvider = provider;

      // A preset provider always owns its endpoint; 'custom' keeps whatever
      // base URL the user configured (or the previous provider's endpoint as
      // a convenient starting point).
      // A preset provider always owns its endpoint: persist the preset URL so
      // the stored value matches what effectiveBaseUrl (and the PocketBase
      // hooks) will actually resolve to. A stale custom URL must never be
      // able to hijack preset traffic or make the provider "revert".
      final String? targetBase = defaultBaseUrl ?? _presetBaseUrls[provider];
      if (targetBase != null && targetBase != _aiBaseUrl) {
        await _pocketBaseService.updateAppSetting('ai_base_url', targetBase);
        _aiBaseUrl = targetBase;
      } else if (targetBase != null) {
        _aiBaseUrl = targetBase;
      }

      await _rememberProvider(provider);
      notifyListeners();
      unawaited(fetchModelsForCurrentEndpoint());
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> setAiBaseUrl(String url) async {
    try {
      await _pocketBaseService.updateAppSetting('ai_base_url', url);
      _aiBaseUrl = url;
      notifyListeners();
      fetchModelsForCurrentEndpoint();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> setAiApiKey(String apiKey) async {
    try {
      await _pocketBaseService.updateAppSetting('ai_api_key', apiKey);
      await _pocketBaseService.updateAppSetting('openrouter_api_key', apiKey);
      _aiApiKey = apiKey;
      notifyListeners();
      if (_customFetchedModels.isEmpty) {
        fetchModelsForCurrentEndpoint();
      }
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> setOpenRouterApiKey(String apiKey) => setAiApiKey(apiKey);

  Future<void> setSelectedModel(String modelId) async {
    try {
      await _pocketBaseService.updateAppSetting('ai_model', modelId);
      _selectedModel = modelId;
      await _rememberModel(modelId);
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  /// Set the automatic fallback model used when the primary model fails.
  Future<void> setFallbackModel(String modelId) async {
    try {
      await _pocketBaseService.updateAppSetting('ai_fallback_model', modelId);
      _fallbackModel = modelId;
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  /// Set reasoning effort for chat completions: off | low | medium | high.
  Future<void> setReasoningEffort(String effort) async {
    final normalized = effort.trim().toLowerCase();
    final value = (normalized == 'off' || normalized == 'low' || normalized == 'medium' || normalized == 'high')
        ? normalized
        : 'low';
    try {
      await _pocketBaseService.updateAppSetting('ai_reasoning_effort', value);
      _reasoningEffort = value;
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  // ────────────────────────── Category Overrides ──────────────────────────

  Future<void> updateCategoryConfig({
    String? systemPrompt,
    String? codeModel,
    String? codePrompt,
    String? imageModel,
    String? imagePrompt,
    String? urlModel,
    String? urlPrompt,
  }) async {
    try {
      if (systemPrompt != null) {
        await _pocketBaseService.updateAppSetting('ai_system_prompt', systemPrompt);
        _aiSystemPrompt = systemPrompt;
      }
      if (codeModel != null) {
        await _pocketBaseService.updateAppSetting('ai_code_model', codeModel);
        _aiCodeModel = codeModel;
      }
      if (codePrompt != null) {
        await _pocketBaseService.updateAppSetting('ai_code_prompt', codePrompt);
        _aiCodePrompt = codePrompt;
      }
      if (imageModel != null) {
        await _pocketBaseService.updateAppSetting('ai_image_model', imageModel);
        _aiImageModel = imageModel;
      }
      if (imagePrompt != null) {
        await _pocketBaseService.updateAppSetting('ai_image_prompt', imagePrompt);
        _aiImagePrompt = imagePrompt;
      }
      if (urlModel != null) {
        await _pocketBaseService.updateAppSetting('ai_url_model', urlModel);
        _aiUrlModel = urlModel;
      }
      if (urlPrompt != null) {
        await _pocketBaseService.updateAppSetting('ai_url_prompt', urlPrompt);
        _aiUrlPrompt = urlPrompt;
      }
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  // ────────────────────────── Embedding & Vector Search ──────────────────────────

  Future<void> updateEmbeddingConfig({
    bool? enabled,
    String? baseUrl,
    String? model,
    String? apiKey,
  }) async {
    try {
      if (enabled != null) {
        await _pocketBaseService.updateAppSetting('embedding_enabled', enabled);
        _embeddingEnabled = enabled;
      }
      if (baseUrl != null) {
        await _pocketBaseService.updateAppSetting('embedding_base_url', baseUrl);
        await _pocketBaseService.updateAppSetting('ai_embedding_endpoint', baseUrl);
        _embeddingBaseUrl = baseUrl;
      }
      if (model != null) {
        await _pocketBaseService.updateAppSetting('embedding_model', model);
        await _pocketBaseService.updateAppSetting('ai_embedding_model', model);
        _embeddingModel = model;
      }
      if (apiKey != null) {
        await _pocketBaseService.updateAppSetting('embedding_api_key', apiKey);
        await _pocketBaseService.updateAppSetting('ai_embedding_api_key', apiKey);
        _embeddingApiKey = apiKey;
      }
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> updateRerankConfig({
    bool? enabled,
    String? endpoint,
    String? model,
    String? apiKey,
  }) async {
    try {
      if (enabled != null) {
        await _pocketBaseService.updateAppSetting('rerank_enabled', enabled);
        _rerankEnabled = enabled;
      }
      if (endpoint != null) {
        await _pocketBaseService.updateAppSetting('rerank_endpoint', endpoint);
        _rerankEndpoint = endpoint;
      }
      if (model != null) {
        await _pocketBaseService.updateAppSetting('rerank_model', model);
        _rerankModel = model;
      }
      if (apiKey != null) {
        await _pocketBaseService.updateAppSetting('rerank_api_key', apiKey);
        _rerankApiKey = apiKey;
      }
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  // ────────────────────────── S1 Fast Decision / Classifier Gateway ──────────────────────────

  Future<void> updateS1Config({
    bool? enabled,
    String? endpoint,
    String? model,
    String? apiKey,
  }) async {
    try {
      if (enabled != null) {
        await _pocketBaseService.updateAppSetting('s1_enabled', enabled);
        _s1Enabled = enabled;
      }
      if (endpoint != null) {
        await _pocketBaseService.updateAppSetting('s1_endpoint', endpoint);
        _s1Endpoint = endpoint;
      }
      if (model != null) {
        await _pocketBaseService.updateAppSetting('s1_model', model);
        _s1Model = model;
      }
      if (apiKey != null) {
        await _pocketBaseService.updateAppSetting('s1_api_key', apiKey);
        _s1ApiKey = apiKey;
      }
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  // ────────────────────────── Agent Discovery ──────────────────────────

  Future<void> scanDiscoveredAgents() async {
    if (_isScanningAgents) return;
    _isScanningAgents = true;
    notifyListeners();

    try {
      final agents = await AgentDiscoveryService.instance.scanAll();
      _discoveredAgents = agents;

      // If active provider matches a discovered agent with models, populate fetched models
      final currentAgent = agents.cast<DiscoveredAgent?>().firstWhere(
            (a) => a?.id == _aiProvider,
            orElse: () => null,
          );
      if (currentAgent != null && currentAgent.availableModels.isNotEmpty) {
        _customFetchedModels = currentAgent.availableModels;
      }
    } catch (e) {
      debugPrint('Agent discovery scan error: $e');
    } finally {
      _isScanningAgents = false;
      notifyListeners();
    }
  }

  Future<void> applyDiscoveredAgent(DiscoveredAgent agent) async {
    if (agent.baseUrl != null && agent.baseUrl!.isNotEmpty) {
      await setAiProvider(agent.id, defaultBaseUrl: agent.baseUrl);
      if (agent.availableModels.isNotEmpty) {
        _customFetchedModels = agent.availableModels;
        if (!agent.availableModels.contains(_selectedModel)) {
          await setSelectedModel(agent.availableModels.first);
        }
      }
    }
  }

  /// Fetches the model list for the configured endpoint.
  ///
  /// Every outcome is reported to the UI: [isFetchingModels] while running,
  /// [fetchModelsInfo] with a success summary, or [fetchModelsError] with the
  /// exact failure (URL + HTTP status / transport error). Previously errors
  /// were only `debugPrint`-ed, so a wrong URL looked like a silent no-op.
  Future<FetchModelsResult> fetchModelsForCurrentEndpoint() async {
    if (_isFetchingModels) {
      return const FetchModelsResult(
        models: [],
        capabilities: {},
        ok: false,
        source: 'none',
        elapsedMs: 0,
        error: 'A model fetch is already running.',
      );
    }

    final base = effectiveBaseUrl;

    _isFetchingModels = true;
    _fetchModelsError = null;
    _fetchModelsInfo = null;
    notifyListeners();

    try {
      final result = await AgentDiscoveryService.instance
          .fetchModelsFromEndpoint(base, apiKey: _aiApiKey);

      if (result.ok) {
        _customFetchedModels = result.models;
        _modelCapabilities = {
          ..._modelCapabilities,
          ...result.capabilities,
        };
        _lastModelsFetchAt = DateTime.now();
        _fetchModelsInfo =
            '${result.models.length} models from ${result.url} '
            '(${result.source}) in ${result.elapsedMs}ms';
        _fetchModelsError = null;
      } else {
        // Keep whatever list we already had — a typo'd URL must not wipe a
        // working model dropdown.
        _fetchModelsError = result.error ?? 'Unknown error while fetching models.';
        _fetchModelsInfo = null;
      }
      return result;
    } catch (e) {
      _fetchModelsError = e.toString();
      DiagnosticsService.instance.error(
        'models',
        'Unexpected error while fetching models from $base',
        error: e,
      );
      return const FetchModelsResult(
        models: [],
        capabilities: {},
        ok: false,
        source: 'none',
        elapsedMs: 0,
      );
    } finally {
      _isFetchingModels = false;
      notifyListeners();
    }
  }

  void clearFetchModelsStatus() {
    _fetchModelsError = null;
    _fetchModelsInfo = null;
    notifyListeners();
  }

  // ────────────────────────── Recents & Favorites ──────────────────────────

  Future<void> toggleFavoriteModel(String modelId) async {
    if (modelId.isEmpty) return;
    _favoriteModels = _favoriteModels.contains(modelId)
        ? _favoriteModels.where((m) => m != modelId).toList()
        : [modelId, ..._favoriteModels];
    notifyListeners();
    await _persistStringList(_favoritesKey, _favoriteModels);
  }

  Future<void> _rememberModel(String modelId) async {
    if (modelId.isEmpty) return;
    _recentModels = _bump(_recentModels, modelId);
    notifyListeners();
    await _persistStringList(_recentModelsKey, _recentModels);
  }

  Future<void> _rememberProvider(String provider) async {
    if (provider.isEmpty) return;
    _recentProviders = _bump(_recentProviders, provider);
    notifyListeners();
    await _persistStringList(_recentProvidersKey, _recentProviders);
  }

  /// Capability tokens for a model id: endpoint metadata first, then the
  /// PocketBase catalog, then id heuristics.
  List<String> capabilitiesFor(String modelId) {
    final fromEndpoint = _modelCapabilities[modelId];
    if (fromEndpoint != null && fromEndpoint.isNotEmpty) {
      return ModelCapabilities.ordered(fromEndpoint);
    }
    AIModel? catalog;
    try {
      catalog = availableModels.firstWhere((m) => m.id == modelId);
    } catch (_) {
      catalog = null;
    }
    return ModelCapabilities.ordered(<String>{
      ...ModelCapabilities.infer(modelId),
      if (catalog?.supportsImages == true) 'vision',
    });
  }

  /// Test seam: injects the provider + base-url pair directly, mirroring what
  /// loadSettings() populates from PocketBase, so endpoint-resolution logic can
  /// be asserted without network I/O.
  @visibleForTesting
  void debugSeedFromSettings(Map<String, dynamic> settings) {
    _aiProvider = (settings['ai_provider'] as String?) ?? _aiProvider;
    _aiBaseUrl = (settings['ai_base_url'] as String?) ?? _aiBaseUrl;
    _aiApiKey = (settings['ai_api_key'] as String?) ?? _aiApiKey;
  }

  /// Test seam: injects an endpoint-fetched model list without network I/O so
  /// widget code can be exercised against gateway-sized catalogs (thousands of
  /// ids), which is where the old dropdown froze.
  @visibleForTesting
  void seedFetchedModels(
    List<String> ids, {
    Map<String, List<String>> capabilities = const {},
  }) {
    _customFetchedModels = List<String>.of(ids);
    _modelCapabilities = {..._modelCapabilities, ...capabilities};
    notifyListeners();
  }

  /// Test seam: injects a fetch-failure banner without network I/O.
  @visibleForTesting
  void seedFetchModelsError(String message) {
    _fetchModelsError = message;
    _fetchModelsInfo = null;
    notifyListeners();
  }

  static List<String> _bump(List<String> list, String item) {
    final next = <String>[item, ...list.where((e) => e != item)];
    return next.length > _maxRecents ? next.sublist(0, _maxRecents) : next;
  }

  static List<String> _asStringList(Object? value) {
    if (value is List) {
      return value.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
    }
    if (value is String && value.trim().startsWith('[')) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is List) {
          return decoded
              .map((e) => e.toString())
              .where((e) => e.isNotEmpty)
              .toList();
        }
      } catch (_) {
        // Not JSON after all — fall through to empty.
      }
    }
    return [];
  }

  Future<void> _persistStringList(String key, List<String> values) async {
    try {
      await _pocketBaseService.updateAppSetting(key, values);
    } catch (e) {
      DiagnosticsService.instance.error(
        'settings',
        'Failed to persist $key',
        error: e,
      );
    }
  }

  // ────────────────────────── Dynamic Prompts ──────────────────────────

  Future<void> _savePrompts() async {
    final promptsJson = <String, dynamic>{};
    _prompts.forEach((key, config) {
      if (_blockedPromptKeys.contains(key)) return;
      promptsJson[key] = config.toJson();
    });
    await _pocketBaseService.updateAppSetting('ai_prompts', promptsJson);
  }

  Future<void> updatePrompt(String name, PromptConfig config) async {
    try {
      _prompts[name] = config;
      await _savePrompts();
      notifyListeners();
    } catch (e) {
      _error = 'Failed to update prompt: $e';
      notifyListeners();
      rethrow;
    }
  }

  Future<void> addPrompt(PromptConfig config) async {
    try {
      _prompts[config.name] = config;
      await _savePrompts();
      notifyListeners();
    } catch (e) {
      _error = 'Failed to add prompt: $e';
      notifyListeners();
      rethrow;
    }
  }

  Future<void> deletePrompt(String name) async {
    try {
      _prompts.remove(name);
      await _savePrompts();
      notifyListeners();
    } catch (e) {
      _error = 'Failed to delete prompt: $e';
      notifyListeners();
      rethrow;
    }
  }

  Future<void> togglePromptEnabled(String name, bool enabled) async {
    if (_prompts.containsKey(name)) {
      _prompts[name]!.enabled = enabled;
      try {
        await _savePrompts();
        notifyListeners();
      } catch (e) {
        _error = 'Failed to save prompt changes: $e';
        notifyListeners();
        rethrow;
      }
    }
  }

  Future<void> togglePromptMainDisplay(String name, bool mainDisplay) async {
    if (_prompts.containsKey(name)) {
      _prompts[name]!.mainDisplay = mainDisplay;
      try {
        await _savePrompts();
        notifyListeners();
      } catch (e) {
        _error = 'Failed to save prompt display settings: $e';
        notifyListeners();
        rethrow;
      }
    }
  }

  AIModel? get currentModel {
    try {
      return availableModels.firstWhere((m) => m.id == _selectedModel);
    } catch (_) {
      return null;
    }
  }

  Map<String, PromptConfig> _getDefaultPrompts() {
    return {
      'title': PromptConfig(
        name: 'title',
        enabled: true,
        prompt: 'Generate a short, descriptive title (3-6 words) for this clipboard content.',
        responseType: 'string',
        mainDisplay: true,
      ),
      'summary': PromptConfig(
        name: 'summary',
        enabled: true,
        prompt: 'Generate a 1-2 sentence concise summary of the content.',
        responseType: 'string',
        mainDisplay: true,
      ),
      'category': PromptConfig(
        name: 'category',
        enabled: true,
        prompt: 'Categorize the content (e.g., Code, Documentation, URL, Note, Configuration, Image).',
        responseType: 'string',
        mainDisplay: false,
      ),
      'tags': PromptConfig(
        name: 'tags',
        enabled: true,
        prompt: 'Generate 2-5 relevant keywords/tags as a JSON array of strings.',
        responseType: 'array',
        mainDisplay: false,
      ),
    };
  }
}
