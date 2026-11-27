/// Capability inference for AI models.
///
/// Two sources, merged:
///  1. Structured fields returned by `/v1/models` (OpenRouter, llama.cpp,
///     LM Studio, vLLM and friends expose `architecture.input_modalities`,
///     `modality`, `capabilities`, `supported_parameters`, ...).
///  2. Heuristics over the model id, because most OpenAI-compatible gateways
///     return a bare `{"id": "..."}` with no metadata at all.
///
/// Canonical tokens: text, vision, audio, video, image_gen, embedding,
/// reasoning, tools.
class ModelCapabilities {
  ModelCapabilities._();

  static const Set<String> known = {
    'text',
    'vision',
    'audio',
    'video',
    'image_gen',
    'embedding',
    'reasoning',
    'tools',
  };

  static const Map<String, String> labels = {
    'text': 'Text',
    'vision': 'Vision',
    'audio': 'Audio',
    'video': 'Video',
    'image_gen': 'Image',
    'embedding': 'Embed',
    'reasoning': 'Reason',
    'tools': 'Tools',
  };

  /// Infers the capability set for a model from its id and (optional)
  /// raw `/v1/models` entry.
  static Set<String> infer(String id, [Map<String, dynamic>? entry]) {
    final caps = <String>{'text'};
    if (entry != null) {
      _fromEntry(entry, caps);
    }
    _fromId(id, caps);
    return caps;
  }

  static void _fromEntry(Map<String, dynamic> entry, Set<String> caps) {
    // OpenRouter /llama.cpp: architecture.input_modalities / output_modalities
    final arch = entry['architecture'];
    if (arch is Map) {
      _scanModalities(arch['input_modalities'], caps, input: true);
      _scanModalities(arch['output_modalities'], caps);
      final modality = arch['modality'];
      if (modality is String) _scanArrowModality(modality, caps);
    }

    // LM Studio: "modality": "text->text+image"
    if (entry['modality'] is String) {
      _scanArrowModality(entry['modality'] as String, caps);
    }

    // Some servers: "modalities": ["text", "image"] (supported IO — the chat
    // -relevant reading of `image` is "can see pictures", so treat as input).
    _scanModalities(entry['modalities'], caps, input: true);

    // llama.cpp: "capabilities": ["completion", ...]
    final capabilities = entry['capabilities'];
    if (capabilities is List) {
      for (final c in capabilities) {
        final value = c.toString().toLowerCase();
        if (value.contains('embedding')) caps.add('embedding');
        if (value.contains('vision') || value.contains('image')) {
          caps.add('vision');
        }
        if (value.contains('audio')) caps.add('audio');
        if (value.contains('tool')) caps.add('tools');
        if (value.contains('rerank')) caps.add('embedding');
      }
    }

    // OpenAI style typing
    final type = entry['type']?.toString().toLowerCase() ?? '';
    if (type.contains('embedding')) caps.add('embedding');
    if (type.contains('image')) caps.add('image_gen');
    if (entry['embedding'] == true) caps.add('embedding');

    // supported_parameters: ["tools", "reasoning", ...]
    final params = entry['supported_parameters'];
    if (params is List) {
      for (final p in params) {
        final value = p.toString().toLowerCase();
        if (value == 'tools' || value == 'tool_choice') caps.add('tools');
        if (value.contains('reasoning') || value == 'thinking') {
          caps.add('reasoning');
        }
        if (value.contains('image')) caps.add('image_gen');
      }
    }

    // OpenRouter: "supported_modalities"
    _scanModalities(entry['supported_modalities'], caps, input: true);
  }

  /// Parses the LM Studio / llama.cpp arrow form: `text->text+image`.
  static void _scanArrowModality(String value, Set<String> caps) {
    final parts = value.split('->');
    if (parts.length == 2) {
      _scanModalities(parts[0].split('+'), caps, input: true);
      _scanModalities(parts[1].split('+'), caps);
    } else {
      _scanModalities(value.split('+'), caps, input: true);
    }
  }

  /// Maps a modality list/string onto canonical capability tokens.
  /// `input: true` means these are INPUT modalities, so `image` means the
  /// model can see pictures (vision) rather than draw them (image_gen).
  static void _scanModalities(Object? value, Set<String> caps,
      {bool input = false}) {
    if (value is String) {
      final normalized = value.toLowerCase();
      if (normalized.contains('text')) caps.add('text');
      if (normalized.contains('image')) {
        caps.add(input ? 'vision' : 'image_gen');
      }
      if (normalized.contains('audio')) caps.add('audio');
      if (normalized.contains('video')) caps.add('video');
      return;
    }
    if (value is List) {
      for (final item in value) {
        _scanModalities(item, caps, input: input);
      }
    }
  }

  static void _fromId(String id, Set<String> caps) {
    final v = id.toLowerCase();

    bool hasAny(List<String> needles) => needles.any(v.contains);

    if (hasAny([
      'vision',
      '-vl',
      'vl-',
      '/vl',
      'llava',
      'minicpm-v',
      'moondream',
      'pixtral',
      'internvl',
      'qwen2-vl',
      'qwen2.5-vl',
      'qwen3-vl',
      'gpt-4o',
      'gpt-4.1',
      'gpt-5',
      'claude',
      'gemini',
      'aurora',
      'mllama',
    ])) {
      caps.add('vision');
    }

    if (hasAny([
      'whisper',
      'audio',
      '-tts',
      'tts-',
      'speech',
      'voice',
      'riva',
      'kokoro',
      'f5-tts',
    ])) {
      caps.add('audio');
    }

    if (hasAny(['video'])) caps.add('video');

    if (hasAny([
      'sdxl',
      'flux',
      'dall-e',
      'stable-diffusion',
      'imagen',
      'midjourney',
      'image-gen',
      'text-to-image',
    ])) {
      caps.add('image_gen');
    }

    if (hasAny([
      'embedding',
      'embed-',
      '-embed',
      'bge-',
      'bge-m',
      'gte-',
      'e5-',
      'retrieval',
      'rerank',
    ])) {
      caps.add('embedding');
      // Embedding models are not chat models.
      caps.remove('vision');
      caps.remove('audio');
      caps.remove('video');
      caps.remove('image_gen');
    }

    if (hasAny([
      'reasoner',
      '-thinking',
      'deepseek-r1',
      'qwq',
      '/r1',
      '-r1',
      'o1-preview',
      'o1-mini',
      'gpt-o',
      'o3',
      'o4-mini',
      'planetthink',
    ])) {
      caps.add('reasoning');
    }

    if (hasAny(['functioncall', 'toolcall', 'tools'])) caps.add('tools');
  }

  /// Stable display order for capability chips.
  static List<String> ordered(Iterable<String> caps) {
    final list = known.where(caps.contains).toList();
    return list;
  }
}
