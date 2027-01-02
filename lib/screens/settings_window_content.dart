import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import '../widgets/ai_history_settings.dart';
import 'package:provider/provider.dart';

import 'history_cleanup_wizard.dart';
import '../providers/clipboard_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/view_provider.dart';
import '../models/dock_layout.dart';
import '../models/todo_item.dart';
import '../services/ai_endpoint_service.dart';
import '../services/export_import_service.dart';
import '../services/jev_triage_service.dart';
import '../services/rerank_service.dart';
import '../services/shortcut_service.dart';

import '../services/vector_search_service.dart';
import '../utils/theme.dart';
import '../widgets/compact_switch.dart';
import '../widgets/curl_import_dialog.dart';
import '../widgets/diagnostics_panel.dart';
import '../widgets/model_picker.dart';

/// Settings UI hosted inside the dedicated settings NSWindow.
///
/// Sidebar navigation (macOS System Settings style) + compact, dense panes.
/// The settings window engine has its own providers:
///   - SettingsProvider (AI config, prompts)
///   - ClipboardProvider (history limit, retention, export/import, dedup)
///   - ViewProvider (grid columns, URL previews)
///   - ShortcutService (global shortcut profiles) - shared via main window
///     is not possible; a fresh instance reads the persisted profile.
class SettingsWindowContent extends StatefulWidget {
  const SettingsWindowContent({super.key});

  @override
  State<SettingsWindowContent> createState() => _SettingsWindowContentState();
}

class _SettingsWindowContentState extends State<SettingsWindowContent> {
  int _selectedPane = 0;

  static const List<_PaneSpec> _panes = [
    _PaneSpec('General', Icons.tune),
    _PaneSpec('AI', Icons.auto_awesome),
    _PaneSpec('History & Data', Icons.storage),
    _PaneSpec('Shortcuts', Icons.keyboard),
  ];

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sidebarColor = isDark ? AppTheme.surfaceDark : AppTheme.baseLight;
    final contentColor = isDark ? AppTheme.baseDark : AppTheme.surfaceLight;

    return Scaffold(
      backgroundColor: contentColor,
      body: Row(
        children: [
          // ── Sidebar ──
          Container(
            width: 190,
            color: sidebarColor,
            padding: const EdgeInsets.only(top: 48),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(
                    'Settings',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color:
                          isDark ? AppTheme.textBright : AppTheme.textPrimary,
                    ),
                  ),
                ),
                ...List.generate(_panes.length, (i) {
                  final selected = _selectedPane == i;
                  return Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                    child: Material(
                      color: selected
                          ? AppTheme.primaryColor.withValues(alpha: 0.18)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => setState(() => _selectedPane = i),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 7),
                          child: Row(
                            children: [
                              Icon(_panes[i].icon,
                                  size: 16,
                                  color: selected
                                      ? AppTheme.primaryColor
                                      : (isDark
                                          ? AppTheme.textSecondary
                                          : AppTheme.textSecondary)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _panes[i].label,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: selected
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: selected
                                        ? AppTheme.primaryColor
                                        : (isDark
                                            ? AppTheme.textPrimary
                                            : AppTheme.textPrimary),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }),
                const Spacer(),
                const Divider(height: 24, indent: 12, endIndent: 12),
                const _SidebarStats(),
                // Bottom-left observability launcher (Stats / Net / Logs).
                const Padding(
                  padding: EdgeInsets.fromLTRB(8, 4, 8, 0),
                  child: DiagnosticsBar(),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 12, 12),
                  child: Text(
                    'ClipboardApp',
                    style:
                        TextStyle(fontSize: 10, color: AppTheme.textSecondary),
                  ),
                ),
              ],
            ),
          ),
          const VerticalDivider(width: 1),
          // ── Content ──
          Expanded(
            child: _buildPane(_panes[_selectedPane].label),
          ),
        ],
      ),
    );
  }

  Widget _buildPane(String label) {
    switch (label) {
      case 'General':
        return const _GeneralPane();
      case 'AI':
        return const _AIPane();
      case 'History & Data':
        return const _DataPane();
      case 'Shortcuts':
        return const _ShortcutsPane();
      default:
        return const SizedBox.shrink();
    }
  }
}

class _PaneSpec {
  final String label;
  final IconData icon;
  const _PaneSpec(this.label, this.icon);
}

// ─────────────────────────── Shared widgets ───────────────────────────

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title.toUpperCase(),
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
            color: Theme.of(context).brightness == Brightness.dark
                ? AppTheme.textSecondary
                : AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        Material(
          // Tiles inside colored Containers paint on the nearest Material —
          // provide a transparent one directly beneath the decoration.
          type: MaterialType.transparency,
          child: Container(
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.dark
                  ? AppTheme.surfaceElevatedDark.withValues(alpha: 0.6)
                  : AppTheme.cardLight,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: Theme.of(context).brightness == Brightness.dark
                    ? AppTheme.borderDark
                    : AppTheme.borderLight,
              ),
            ),
            child: Column(children: children),
          ),
        ),
        const SizedBox(height: 18),
      ],
    );
  }
}

class _RowToggle extends StatelessWidget {
  const _RowToggle({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w500)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: const TextStyle(
                        fontSize: 11.5, color: AppTheme.textSecondary)),
              ],
            ),
          ),
          CompactSwitch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

// ─────────────────────────── General pane ───────────────────────────

class _GeneralPane extends StatelessWidget {
  const _GeneralPane();

  @override
  Widget build(BuildContext context) {
    final vp = context.watch<ViewProvider>();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
      children: [
        _Section(title: 'Appearance', children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Card Preview Height',
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w500)),
                      Text('${vp.cardHeight}px preview',
                          style: const TextStyle(
                              fontSize: 11.5, color: AppTheme.textSecondary)),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Shorter cards',
                  icon: const Icon(Icons.remove_circle_outline, size: 20),
                  onPressed: vp.cardHeight > 60
                      ? () => vp.setCardHeight(vp.cardHeight - 20)
                      : null,
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppTheme.surfaceElevatedDark
                        : AppTheme.borderLight,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text('${vp.cardHeight}px',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
                IconButton(
                  tooltip: 'Taller cards',
                  icon: const Icon(Icons.add_circle_outline, size: 20),
                  onPressed: vp.cardHeight < 400
                      ? () => vp.setCardHeight(vp.cardHeight + 20)
                      : null,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Grid Columns',
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w500)),
                      Text('${vp.gridColumns} columns',
                          style: const TextStyle(
                              fontSize: 11.5, color: AppTheme.textSecondary)),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.remove_circle_outline, size: 20),
                  onPressed: vp.gridColumns > 2
                      ? () => vp.setGridColumns(vp.gridColumns - 1)
                      : null,
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppTheme.surfaceElevatedDark
                        : AppTheme.borderLight,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text('${vp.gridColumns}',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
                IconButton(
                  icon: const Icon(Icons.add_circle_outline, size: 20),
                  onPressed: vp.gridColumns < 6
                      ? () => vp.setGridColumns(vp.gridColumns + 1)
                      : null,
                ),
              ],
            ),
          ),
          _RowToggle(
            title: 'Pin Window',
            subtitle: 'Keep the panel open when it loses focus',
            value: vp.isPinned,
            onChanged: (v) => vp.setPinned(v),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(children: [
              const Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text('Panel Position',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w500)),
                    Text(
                        'Bottom is wider. Side panels use one readable card column.',
                        style: TextStyle(
                            fontSize: 11.5, color: AppTheme.textSecondary))
                  ])),
              SegmentedButton<DockOrientation>(
                  segments: const [
                    ButtonSegment(
                        value: DockOrientation.bottom,
                        icon: Icon(Icons.dock_rounded, size: 15),
                        label: Text('Bottom')),
                    ButtonSegment(
                        value: DockOrientation.left,
                        icon: Icon(Icons.align_horizontal_left_rounded, size: 15),
                        label: Text('Left')),
                    ButtonSegment(
                        value: DockOrientation.right,
                        icon: Icon(Icons.align_horizontal_right_rounded, size: 15),
                        label: Text('Right')),
                  ],
                  selected: {
                    vp.dockOrientation
                  },
                  onSelectionChanged: (v) => vp.setDockOrientation(v.first),
                  style:
                      const ButtonStyle(visualDensity: VisualDensity.compact)),
            ]),
          ),
          _RowToggle(
            title: 'URL Previews',
            subtitle: 'Show rich link preview cards',
            value: vp.showUrlPreviews,
            onChanged: (v) => vp.setShowUrlPreviews(v),
          ),
          _RowToggle(
            title: 'Prefetch URL Metadata',
            subtitle: 'Fetch metadata proactively on copy',
            value: vp.prefetchUrlMetadata,
            onChanged: (v) => vp.setPrefetchUrlMetadata(v),
          ),
        ]),
        _Section(title: 'Paste Order', children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                const Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text('Paste Stack Order',
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w500)),
                      Text(
                          'When pasting multiple selected items: oldest first preserves sequence, newest first behaves like a stack.',
                          style: TextStyle(
                              fontSize: 11.5, color: AppTheme.textSecondary))
                    ])),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'fifo', label: Text('Oldest first')),
                    ButtonSegment(value: 'lifo', label: Text('Newest first')),
                  ],
                  selected: {vp.pasteStackOrder},
                  onSelectionChanged: (s) => vp.setPasteStackOrder(s.first),
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
          ),
        ]),
        const _Section(title: 'System & Startup', children: [
          _LaunchAtLoginToggle(),
        ]),
      ],
    );
  }
}

class _LaunchAtLoginToggle extends StatefulWidget {
  const _LaunchAtLoginToggle();

  @override
  State<_LaunchAtLoginToggle> createState() => _LaunchAtLoginToggleState();
}

class _LaunchAtLoginToggleState extends State<_LaunchAtLoginToggle> {
  bool _enabled = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _checkStatus();
  }

  Future<void> _checkStatus() async {
    final shortcutService = context.read<ShortcutService>();
    final isEnabled = await shortcutService.getLaunchAtLogin();
    if (mounted) {
      setState(() {
        _enabled = isEnabled;
        _loading = false;
      });
    }
  }

  Future<void> _toggle(bool value) async {
    setState(() => _loading = true);
    final shortcutService = context.read<ShortcutService>();
    final success = await shortcutService.setLaunchAtLogin(value);
    if (mounted) {
      setState(() {
        _enabled = success ? value : _enabled;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return _RowToggle(
      title: 'Launch at Login',
      subtitle: 'Start Clipboard App automatically in the background on startup',
      value: _enabled,
      onChanged: (v) {
        if (!_loading) {
          _toggle(v);
        }
      },
    );
  }
}

// ─────────────────────────── AI pane ───────────────────────────

class _AIPane extends StatefulWidget {
  const _AIPane();

  @override
  State<_AIPane> createState() => _AIPaneState();
}

class _AIPaneState extends State<_AIPane> {
  final _apiKeyController = TextEditingController();
  final _baseUrlController = TextEditingController();

  // Category overrides
  final _codeModelController = TextEditingController();
  final _codePromptController = TextEditingController();
  final _urlModelController = TextEditingController();
  final _urlPromptController = TextEditingController();
  final _systemPromptController = TextEditingController();

  // Embedding & Rerank
  final _embeddingBaseUrlController = TextEditingController();
  final _embeddingModelController = TextEditingController();
  final _embeddingApiKeyController = TextEditingController();
  final _rerankEndpointController = TextEditingController();
  final _rerankModelController = TextEditingController();
  final _rerankApiKeyController = TextEditingController();

  // S1 Gateway Controller
  final _s1EndpointController = TextEditingController();
  final _s1ModelController = TextEditingController();
  final _s1ApiKeyController = TextEditingController();
  bool _obscureS1Key = true;
  bool _isTestingS1 = false;
  String? _s1TestResult;
  bool? _s1TestSuccess;
  String? _s1TestDetails;

  bool _obscureKey = true;
  bool _obscureEmbedKey = true;
  bool _initialized = false;

  bool _isTestingAi = false;
  String? _aiTestResult;
  bool? _aiTestSuccess;
  String? _aiTestDetails;

  bool _isTestingEmbedding = false;
  String? _embeddingTestResult;
  bool? _embeddingTestSuccess;
  String? _embeddingTestDetails;

  bool _isTestingRerank = false;
  String? _rerankTestResult;
  bool? _rerankTestSuccess;
  String? _rerankTestDetails;

  @override
  void dispose() {
    _apiKeyController.dispose();
    _baseUrlController.dispose();
    _codeModelController.dispose();
    _codePromptController.dispose();
    _urlModelController.dispose();
    _urlPromptController.dispose();
    _systemPromptController.dispose();
    _embeddingBaseUrlController.dispose();
    _embeddingModelController.dispose();
    _embeddingApiKeyController.dispose();
    _rerankEndpointController.dispose();
    _rerankModelController.dispose();
    _rerankApiKeyController.dispose();
    _s1EndpointController.dispose();
    _s1ModelController.dispose();
    _s1ApiKeyController.dispose();
    super.dispose();
  }

  void _syncFromSettings(SettingsProvider s) {
    if (_initialized) return;
    _apiKeyController.text = s.aiApiKey;
    _baseUrlController.text = s.effectiveBaseUrl;
    _codeModelController.text = s.aiCodeModel;
    _codePromptController.text = s.aiCodePrompt;
    _urlModelController.text = s.aiUrlModel;
    _urlPromptController.text = s.aiUrlPrompt;
    _systemPromptController.text = s.aiSystemPrompt;

    _embeddingBaseUrlController.text = s.embeddingBaseUrl;
    _embeddingModelController.text = s.embeddingModel;
    _embeddingApiKeyController.text = s.embeddingApiKey;

    _rerankEndpointController.text = s.rerankEndpoint;
    _rerankModelController.text = s.rerankModel;
    _rerankApiKeyController.text = s.rerankApiKey;

    _s1EndpointController.text = s.s1Endpoint;
    _s1ModelController.text = s.s1Model;
    _s1ApiKeyController.text = s.s1ApiKey;

    _initialized = true;
  }

  /// Sends a one-shot completion through the shared endpoint prober, so the
  /// "Test Connection" button and the per-model test buttons in the model
  /// picker exercise exactly the same code path.
  Future<void> _testAiConnection(SettingsProvider settings) async {
    setState(() {
      _isTestingAi = true;
      _aiTestResult = null;
      _aiTestSuccess = null;
      _aiTestDetails = null;
    });

    final baseUrl = _baseUrlController.text.trim();
    final result = await AiEndpointService.instance.testModel(
      baseUrl: baseUrl.isEmpty ? settings.effectiveBaseUrl : baseUrl,
      apiKey: _apiKeyController.text.trim(),
      model: settings.selectedModel,
    );

    if (!mounted) return;
    setState(() {
      _isTestingAi = false;
      _aiTestSuccess = result.ok;
      _aiTestResult = result.message;
      _aiTestDetails = result.details;
    });
  }

  Future<void> _testEmbedding() async {
    setState(() {
      _isTestingEmbedding = true;
      _embeddingTestResult = null;
      _embeddingTestSuccess = null;
      _embeddingTestDetails = null;
    });

    final res = await VectorSearchService.instance.testEmbedding(
      baseUrl: _embeddingBaseUrlController.text,
      apiKey: _embeddingApiKeyController.text,
      model: _embeddingModelController.text,
    );

    setState(() {
      _isTestingEmbedding = false;
      _embeddingTestSuccess = res.success;
      _embeddingTestResult = res.message;
      if (res.sampleVector != null) {
        _embeddingTestDetails =
            'Vector sample: [${res.sampleVector!.map((v) => v.toStringAsFixed(4)).join(', ')}...]';
      } else {
        _embeddingTestDetails = res.errorDetails;
      }
    });
  }

  Future<void> _testReranker() async {
    setState(() {
      _isTestingRerank = true;
      _rerankTestResult = null;
      _rerankTestSuccess = null;
      _rerankTestDetails = null;
    });

    final res = await RerankService.instance.testRerank(
      endpoint: _rerankEndpointController.text,
      apiKey: _rerankApiKeyController.text,
      model: _rerankModelController.text,
    );

    setState(() {
      _isTestingRerank = false;
      _rerankTestSuccess = res.success;
      _rerankTestResult = res.message;
      _rerankTestDetails = res.errorDetails;
    });
  }

  Future<void> _testS1Classifier() async {
    setState(() {
      _isTestingS1 = true;
      _s1TestResult = null;
      _s1TestSuccess = null;
      _s1TestDetails = null;
    });

    final endpoint = _s1EndpointController.text.trim();
    final model = _s1ModelController.text.trim();
    final apiKey = _s1ApiKeyController.text.trim();

    try {
      final verdict = await JevTriageService.instance.classifyWithS1(
        content: 'function calculateTotal(price, tax) { return price + tax; }',
        endpoint: endpoint.isEmpty ? null : endpoint,
        model: model.isEmpty ? null : model,
        apiKey: apiKey.isEmpty ? null : apiKey,
        sourceApp: 'VS Code',
      );

      if (mounted) {
        setState(() {
          _isTestingS1 = false;
          if (verdict != null) {
            _s1TestSuccess = true;
            _s1TestResult =
                'Verdict: ${verdict.category} (${(verdict.confidence * 100).toInt()}% confidence)';
            _s1TestDetails =
                'Reason: ${verdict.reason}\nSuggested Tags: ${verdict.suggestedTags.join(", ")}';
          } else {
            _s1TestSuccess = false;
            _s1TestResult = 'Failed to connect to S1 Gateway';
            _s1TestDetails =
                'Ensure S1 Gateway is running at ${endpoint.isEmpty ? JevTriageService.defaultS1Endpoint : endpoint} or check model/path.';
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isTestingS1 = false;
          _s1TestSuccess = false;
          _s1TestResult = 'S1 Test Error: $e';
        });
      }
    }
  }

  Widget _buildStatusBanner({
    required bool isLoading,
    required bool? success,
    required String? message,
    String? details,
    VoidCallback? onDismiss,
  }) {
    if (isLoading) {
      return Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: AppTheme.primaryColor.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(6),
          border:
              Border.all(color: AppTheme.primaryColor.withValues(alpha: 0.25)),
        ),
        child: const Row(
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 8),
            Text(
              'Testing connection...',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500),
            ),
          ],
        ),
      );
    }

    if (success == null || message == null) return const SizedBox.shrink();

    final isOk = success;
    final color = isOk ? Colors.green : Colors.red;

    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isOk
                    ? Icons.check_circle_outline_rounded
                    : Icons.error_outline_rounded,
                size: 15,
                color: color,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: isOk ? Colors.green.shade400 : Colors.red.shade400,
                  ),
                ),
              ),
              if (onDismiss != null)
                InkWell(
                  onTap: onDismiss,
                  child: const Icon(Icons.close_rounded,
                      size: 13, color: AppTheme.textSecondary),
                ),
            ],
          ),
          if (details != null && details.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              details,
              style: const TextStyle(
                fontSize: 10.5,
                fontFamily: 'monospace',
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    _syncFromSettings(settings);

    const providerOptions = [
      DropdownMenuItem(value: "openrouter", child: Text("OpenRouter (Cloud)")),
      DropdownMenuItem(value: "ollama", child: Text("Ollama (Local :11434)")),
      DropdownMenuItem(
          value: "lmstudio", child: Text("LM Studio (Local :1234)")),
      DropdownMenuItem(value: "omniroute", child: Text("OmniRoute (:20128)")),
      DropdownMenuItem(value: "vllm", child: Text("vLLM Server (:8000)")),
      DropdownMenuItem(value: "openai", child: Text("OpenAI API")),
      DropdownMenuItem(
          value: "custom", child: Text("Custom OpenAI-compatible")),
    ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
      children: [
        if (settings.isLoading)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (settings.error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text("Error: ${settings.error}",
                style: const TextStyle(color: Colors.red, fontSize: 12)),
          ),

        // ── Main Analysis Toggle ──
        _Section(title: "Analysis", children: [
          _RowToggle(
            title: "Enable AI Analysis",
            subtitle: "Analyze clipboard content automatically",
            value: settings.aiEnabled,
            onChanged: (v) async {
              final messenger = ScaffoldMessenger.of(context);
              try {
                await settings.setAiEnabled(v);
              } catch (e) {
                messenger.showSnackBar(SnackBar(
                    content: Text("Failed to update: $e"),
                    backgroundColor: Colors.red));
              }
            },
          ),
        ]),

        const SizedBox(height: 16),

        const AiHistorySettings(showVision: false),
        const SizedBox(height: 16),

        // ── Discovered AI Servers & Agents ──
        _Section(
          title: "Detected AI Environments",
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        "Local Servers & Installed Agents",
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                      TextButton.icon(
                        onPressed: settings.isScanningAgents
                            ? null
                            : () => settings.scanDiscoveredAgents(),
                        icon: settings.isScanningAgents
                            ? const SizedBox(
                                width: 12,
                                height: 12,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.refresh, size: 14),
                        label:
                            const Text("Scan", style: TextStyle(fontSize: 11)),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (settings.discoveredAgents.isEmpty &&
                      !settings.isScanningAgents)
                    const Text("No local servers or agent CLIs detected.",
                        style: TextStyle(
                            fontSize: 11, color: AppTheme.textSecondary))
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: settings.discoveredAgents.map((agent) {
                        final isActiveServer =
                            agent.isServer && agent.isRunning;
                        return Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppTheme.borderDark
                                : AppTheme.borderLight,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isActiveServer
                                  ? AppTheme.emeraldColor.withValues(alpha: 0.5)
                                  : (agent.isInstalled
                                      ? AppTheme.primaryColor
                                          .withValues(alpha: 0.3)
                                      : AppTheme.iconMutedDark
                                          .withValues(alpha: 0.2)),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                isActiveServer
                                    ? Icons.check_circle_rounded
                                    : (agent.isInstalled
                                        ? Icons.verified_user_rounded
                                        : Icons.sensors_off_rounded),
                                size: 13,
                                color: isActiveServer
                                    ? Colors.green
                                    : (agent.isInstalled
                                        ? AppTheme.primaryColor
                                        : AppTheme.iconMutedDark),
                              ),
                              const SizedBox(width: 6),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    agent.name,
                                    style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600),
                                  ),
                                  Text(
                                    isActiveServer
                                        ? "Active (${agent.availableModels.length} models)"
                                        : (agent.isInstalled
                                            ? "CLI Installed"
                                            : "Offline"),
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      color: isActiveServer
                                          ? Colors.green
                                          : (agent.isInstalled
                                              ? Colors.blue
                                              : AppTheme.textSecondary),
                                    ),
                                  ),
                                ],
                              ),
                              if (isActiveServer) ...[
                                const SizedBox(width: 8),
                                InkWell(
                                  onTap: () async {
                                    final messenger =
                                        ScaffoldMessenger.of(context);
                                    await settings.applyDiscoveredAgent(agent);
                                    _baseUrlController.text =
                                        settings.effectiveBaseUrl;
                                    messenger.showSnackBar(SnackBar(
                                      content:
                                          Text("Connected to ${agent.name}!"),
                                      backgroundColor: Colors.green,
                                      duration: const Duration(seconds: 2),
                                    ));
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color:
                                          Colors.green.withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Text("Use",
                                        style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.green)),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        );
                      }).toList(),
                    ),
                ],
              ),
            ),
          ],
        ),

        const SizedBox(height: 16),

        // ── Provider & Connection ──
        _Section(title: "Provider & Connection", children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text("AI Provider",
                    style: TextStyle(
                        fontSize: 11.5, color: AppTheme.textSecondary)),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  initialValue:
                      providerOptions.any((m) => m.value == settings.aiProvider)
                          ? settings.aiProvider
                          : "custom",
                  isExpanded: true,
                  style: TextStyle(
                      fontSize: 13,
                      color:
                          isDark ? AppTheme.textBright : AppTheme.textPrimary),
                  decoration: const InputDecoration(
                    isDense: true,
                    border: OutlineInputBorder(),
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  items: providerOptions,
                  onChanged: (val) async {
                    if (val == null) return;
                    await settings.setAiProvider(val);
                    _baseUrlController.text = settings.effectiveBaseUrl;
                  },
                ),

                // Quick switch: recently used providers
                if (settings.recentProviders.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final p in settings.recentProviders.take(6))
                        ActionChip(
                          avatar: Icon(
                            p == settings.aiProvider
                                ? Icons.check_circle_rounded
                                : Icons.history_rounded,
                            size: 12,
                            color: p == settings.aiProvider
                                ? AppTheme.emeraldColor
                                : AppTheme.textSecondary,
                          ),
                          label: Text(
                            p,
                            style: const TextStyle(fontSize: 10.5),
                          ),
                          visualDensity: VisualDensity.compact,
                          onPressed: p == settings.aiProvider
                              ? null
                              : () async {
                                  await settings.setAiProvider(p);
                                  _baseUrlController.text =
                                      settings.effectiveBaseUrl;
                                },
                        ),
                    ],
                  ),
                ]
              ],
            ),
          ),

          // Base URL
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text("API Base URL (OpenAI-compatible)",
                    style: TextStyle(
                        fontSize: 11.5, color: AppTheme.textSecondary)),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _baseUrlController,
                        style: const TextStyle(fontSize: 12.5),
                        decoration: const InputDecoration(
                          hintText: "e.g. http://127.0.0.1:11434/v1",
                          isDense: true,
                          border: OutlineInputBorder(),
                          contentPadding:
                              EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        try {
                          await settings
                              .setAiBaseUrl(_baseUrlController.text.trim());
                          messenger.showSnackBar(const SnackBar(
                              content: Text("Base URL saved"),
                              backgroundColor: Colors.green));
                        } catch (e) {
                          messenger.showSnackBar(SnackBar(
                              content: Text("Error: $e"),
                              backgroundColor: Colors.red));
                        }
                      },
                      child: const Text("Save"),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // API Key
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text("API Key",
                        style: TextStyle(
                            fontSize: 11.5, color: AppTheme.textSecondary)),
                    Text(
                      settings.aiProvider == "ollama" ||
                              settings.aiProvider == "lmstudio"
                          ? "(Optional for local servers)"
                          : "(Required for cloud providers)",
                      style: const TextStyle(
                          fontSize: 10.5, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _apiKeyController,
                        obscureText: _obscureKey,
                        style: const TextStyle(fontSize: 12.5),
                        decoration: InputDecoration(
                          hintText:
                              settings.hasApiKey ? "••••••••" : "Paste API key",
                          isDense: true,
                          border: const OutlineInputBorder(),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                          suffixIcon: IconButton(
                            icon: Icon(
                                _obscureKey
                                    ? Icons.visibility
                                    : Icons.visibility_off,
                                size: 16),
                            onPressed: () =>
                                setState(() => _obscureKey = !_obscureKey),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        try {
                          await settings
                              .setAiApiKey(_apiKeyController.text.trim());
                          messenger.showSnackBar(const SnackBar(
                              content: Text("API key saved"),
                              backgroundColor: Colors.green));
                        } catch (e) {
                          messenger.showSnackBar(SnackBar(
                              content: Text("Error: $e"),
                              backgroundColor: Colors.red));
                        }
                      },
                      child: const Text("Save"),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // ── Primary & fallback models ──
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text("Primary AI Model",
                        style: TextStyle(
                            fontSize: 11.5, color: AppTheme.textSecondary)),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton.icon(
                          onPressed: settings.isFetchingModels
                              ? null
                              : () =>
                                  settings.fetchModelsForCurrentEndpoint(),
                          icon: settings.isFetchingModels
                              ? const SizedBox(
                                  width: 12,
                                  height: 12,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2))
                              : const Icon(Icons.download_rounded,
                                  size: 13),
                          label: Text(
                              settings.isFetchingModels
                                  ? "Fetching…"
                                  : "Fetch Models",
                              style: const TextStyle(fontSize: 10.5)),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding:
                                const EdgeInsets.symmetric(horizontal: 6),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () async {
                            await showCurlImportDialog(context,
                                settings: settings);
                            if (!mounted) return;
                            // The import rewrites provider/URL/key/model in
                            // the backend — mirror them into the fields.
                            _baseUrlController.text = settings.effectiveBaseUrl;
                            _apiKeyController.text = settings.aiApiKey;
                            setState(() {});
                          },
                          icon: const Icon(Icons.code_rounded, size: 13),
                          label: const Text("cURL",
                              style: TextStyle(fontSize: 10.5)),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding:
                                const EdgeInsets.symmetric(horizontal: 6),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 6),

                // Fetch outcome — failures are NEVER silent any more.
                if (settings.isFetchingModels) ...[
                  const LinearProgressIndicator(minHeight: 2),
                  const SizedBox(height: 10),
                ],
                _buildStatusBanner(
                  isLoading: false,
                  success: settings.fetchModelsError == null,
                  message:
                      settings.fetchModelsError ?? settings.fetchModelsInfo,
                  details: settings.fetchModelsError,
                  onDismiss: settings.clearFetchModelsStatus,
                ),
                const SizedBox(height: 8),

                ModelPickerField(
                  settings: settings,
                  value: settings.selectedModel,
                  onChanged: (id) async {
                    final messenger = ScaffoldMessenger.of(context);
                    try {
                      await settings.setSelectedModel(id);
                      messenger.showSnackBar(const SnackBar(
                          content: Text("Model updated"),
                          duration: Duration(seconds: 1),
                          backgroundColor: Colors.green));
                    } catch (e) {
                      messenger.showSnackBar(SnackBar(
                          content: Text("Failed to save model: $e"),
                          backgroundColor: Colors.red));
                    }
                  },
                ),

                const SizedBox(height: 14),
                const Text("Fallback AI Model (optional)",
                    style: TextStyle(
                        fontSize: 11.5, color: AppTheme.textSecondary)),
                const SizedBox(height: 6),
                ModelPickerField(
                  settings: settings,
                  value: settings.fallbackModel,
                  hint: "None — no automatic fallback",
                  allowClear: true,
                  showTest: false,
                  onChanged: (id) async {
                    final messenger = ScaffoldMessenger.of(context);
                    try {
                      await settings.setFallbackModel(id);
                      messenger.showSnackBar(const SnackBar(
                          content: Text("Fallback model updated"),
                          duration: Duration(seconds: 1),
                          backgroundColor: Colors.green));
                    } catch (e) {
                      messenger.showSnackBar(SnackBar(
                          content: Text("Failed to save fallback: $e"),
                          duration: const Duration(seconds: 2),
                          backgroundColor: Colors.red));
                    }
                  },
                ),

                // ── Favorites & recents quick access ──
                if (settings.favoriteModels.isNotEmpty ||
                    settings.recentModels.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  const Text("Quick access",
                      style: TextStyle(
                          fontSize: 11.5, color: AppTheme.textSecondary)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final id in <String>{
                        ...settings.favoriteModels,
                        ...settings.recentModels
                            .where((m) => !settings.favoriteModels.contains(m)),
                      }.take(8))
                        ActionChip(
                          avatar: Icon(
                            settings.favoriteModels.contains(id)
                                ? Icons.star_rounded
                                : Icons.history_rounded,
                            size: 12,
                            color: settings.favoriteModels.contains(id)
                                ? const Color(0xFFF0A93B)
                                : AppTheme.textSecondary,
                          ),
                          label: Text(
                            id,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 10.5, fontFamily: 'monospace'),
                          ),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => settings.setSelectedModel(id),
                        ),
                    ],
                  ),
                ],

                const SizedBox(height: 12),
                const Text("Reasoning Effort",
                    style: TextStyle(
                        fontSize: 11.5, color: AppTheme.textSecondary)),
                const SizedBox(height: 6),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                        value: 'off',
                        label: Text('Off', style: TextStyle(fontSize: 11))),
                    ButtonSegment(
                        value: 'low',
                        label: Text('Low', style: TextStyle(fontSize: 11))),
                    ButtonSegment(
                        value: 'medium',
                        label: Text('Medium', style: TextStyle(fontSize: 11))),
                    ButtonSegment(
                        value: 'high',
                        label: Text('High', style: TextStyle(fontSize: 11))),
                  ],
                  selected: {settings.reasoningEffort},
                  onSelectionChanged: (selection) async {
                    if (selection.isEmpty) return;
                    final messenger = ScaffoldMessenger.of(context);
                    try {
                      await settings.setReasoningEffort(selection.first);
                    } catch (e) {
                      messenger.showSnackBar(SnackBar(
                          content: Text("Failed to save reasoning effort: $e"),
                          backgroundColor: Colors.red));
                    }
                  },
                ),

                const SizedBox(height: 10),
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: _isTestingAi
                          ? null
                          : () => _testAiConnection(settings),
                      icon: _isTestingAi
                          ? const SizedBox(
                              width: 12,
                              height: 12,
                              child:
                                  CircularProgressIndicator(strokeWidth: 1.5),
                            )
                          : const Icon(Icons.bolt_rounded, size: 14),
                      label: Text(
                          _isTestingAi ? "Testing..." : "Test Connection",
                          style: const TextStyle(fontSize: 11.5)),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                      ),
                    ),
                  ],
                ),
                _buildStatusBanner(
                  isLoading: _isTestingAi,
                  success: _aiTestSuccess,
                  message: _aiTestResult,
                  details: _aiTestDetails,
                  onDismiss: () => setState(() {
                    _aiTestSuccess = null;
                    _aiTestResult = null;
                    _aiTestDetails = null;
                  }),
                ),
              ],
            ),
          ),
        ]),

        const SizedBox(height: 16),

        // Vision lives directly under the main model configuration: same
        // endpoint/key, only the model differs.
        const AiHistorySettings(showBackfill: false, compactVision: true),

        const SizedBox(height: 16),

        // ── Category Overrides ──
        _Section(
          title: "Category Prompts & Model Overrides",
          children: [
            Theme(
              data:
                  Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                title: const Text("Customize Prompts & Models by Type",
                    style:
                        TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                subtitle: const Text(
                  "Configure specialized handling for Code, Images, URLs, and Text",
                  style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                ),
                children: [
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Code override
                        const Text("Code Snippets",
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 4),
                        TextField(
                          controller: _codeModelController,
                          style: const TextStyle(fontSize: 11.5),
                          decoration: const InputDecoration(
                            labelText:
                                "Model Override (optional e.g. qwen2.5-coder)",
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _codePromptController,
                          maxLines: 2,
                          style: const TextStyle(fontSize: 11.5),
                          decoration: const InputDecoration(
                            labelText: "System Prompt Override for Code",
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const Divider(height: 20),

                        // URL override
                        const Text("URLs & Web Links",
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 4),
                        TextField(
                          controller: _urlPromptController,
                          maxLines: 2,
                          style: const TextStyle(fontSize: 11.5),
                          decoration: const InputDecoration(
                            labelText: "Custom Summarization Prompt for URLs",
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const Divider(height: 20),

                        // General System Prompt
                        const Text("General System Prompt",
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 4),
                        TextField(
                          controller: _systemPromptController,
                          maxLines: 2,
                          style: const TextStyle(fontSize: 11.5),
                          decoration: const InputDecoration(
                            labelText: "Global System Instruction Override",
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),

                        Align(
                          alignment: Alignment.centerRight,
                          child: ElevatedButton(
                            onPressed: () async {
                              final messenger = ScaffoldMessenger.of(context);
                              try {
                                await settings.updateCategoryConfig(
                                  systemPrompt:
                                      _systemPromptController.text.trim(),
                                  codeModel: _codeModelController.text.trim(),
                                  codePrompt: _codePromptController.text.trim(),
                                  urlModel: _urlModelController.text.trim(),
                                  urlPrompt: _urlPromptController.text.trim(),
                                );
                                messenger.showSnackBar(const SnackBar(
                                    content: Text("Category settings saved"),
                                    backgroundColor: Colors.green));
                              } catch (e) {
                                messenger.showSnackBar(SnackBar(
                                    content: Text("Error: $e"),
                                    backgroundColor: Colors.red));
                              }
                            },
                            child: const Text("Save Category Settings"),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),

        const SizedBox(height: 16),

        // ── Vector Search & Embeddings ──
        _Section(
          title: "Vector Embeddings & Semantic Search",
          children: [
            _RowToggle(
              title: "Enable Vector Indexing & Search",
              subtitle:
                  "Generate embeddings for clips and enable semantic search",
              value: settings.embeddingEnabled,
              onChanged: (v) async {
                await settings.updateEmbeddingConfig(enabled: v);
              },
            ),
            Theme(
              data:
                  Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                title: const Text("Embedding & Reranker Configuration",
                    style:
                        TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                subtitle: const Text(
                  "Configure BGE-M3 / OpenAI endpoints and cross-encoder reranker",
                  style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                ),
                children: [
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: _embeddingBaseUrlController,
                          style: const TextStyle(fontSize: 11.5),
                          decoration: const InputDecoration(
                            labelText:
                                "Embedding Base URL (e.g. http://127.0.0.1:11434/v1)",
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _embeddingModelController,
                          style: const TextStyle(fontSize: 11.5),
                          decoration: const InputDecoration(
                            labelText:
                                "Embedding Model (e.g. BAAI/bge-m3 or text-embedding-3-small)",
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _embeddingApiKeyController,
                          obscureText: _obscureEmbedKey,
                          style: const TextStyle(fontSize: 11.5),
                          decoration: InputDecoration(
                            labelText: "Embedding API Key (optional for local)",
                            isDense: true,
                            border: const OutlineInputBorder(),
                            suffixIcon: IconButton(
                              icon: Icon(
                                  _obscureEmbedKey
                                      ? Icons.visibility
                                      : Icons.visibility_off,
                                  size: 15),
                              onPressed: () => setState(
                                  () => _obscureEmbedKey = !_obscureEmbedKey),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            OutlinedButton.icon(
                              onPressed: _isTestingEmbedding
                                  ? null
                                  : _testEmbedding,
                              icon: _isTestingEmbedding
                                  ? const SizedBox(
                                      width: 12,
                                      height: 12,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 1.5),
                                    )
                                  : const Icon(Icons.bolt_rounded, size: 14),
                              label: Text(
                                  _isTestingEmbedding
                                      ? "Testing..."
                                      : "Test Embedding",
                                  style: const TextStyle(fontSize: 11.5)),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                              ),
                            ),
                          ],
                        ),
                        _buildStatusBanner(
                          isLoading: _isTestingEmbedding,
                          success: _embeddingTestSuccess,
                          message: _embeddingTestResult,
                          details: _embeddingTestDetails,
                          onDismiss: () => setState(() {
                            _embeddingTestSuccess = null;
                            _embeddingTestResult = null;
                            _embeddingTestDetails = null;
                          }),
                        ),
                        const Divider(height: 20),

                        // Reranker
                        _RowToggle(
                          title: "Enable Cross-Encoder Reranker",
                          subtitle:
                              "Rerank candidate clips using BGE-reranker for high precision",
                          value: settings.rerankEnabled,
                          onChanged: (v) async {
                            await settings.updateRerankConfig(enabled: v);
                          },
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _rerankEndpointController,
                          style: const TextStyle(fontSize: 11.5),
                          decoration: const InputDecoration(
                            labelText:
                                "Rerank Endpoint (e.g. http://127.0.0.1:11434/v1/rerank)",
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _rerankModelController,
                          style: const TextStyle(fontSize: 11.5),
                          decoration: const InputDecoration(
                            labelText:
                                "Rerank Model (e.g. BAAI/bge-reranker-v2-m3)",
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            OutlinedButton.icon(
                              onPressed: _isTestingRerank ? null : _testReranker,
                              icon: _isTestingRerank
                                  ? const SizedBox(
                                      width: 12,
                                      height: 12,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 1.5),
                                    )
                                  : const Icon(Icons.bolt_rounded, size: 14),
                              label: Text(
                                  _isTestingRerank
                                      ? "Testing..."
                                      : "Test Reranker",
                                  style: const TextStyle(fontSize: 11.5)),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                              ),
                            ),
                          ],
                        ),
                        _buildStatusBanner(
                          isLoading: _isTestingRerank,
                          success: _rerankTestSuccess,
                          message: _rerankTestResult,
                          details: _rerankTestDetails,
                          onDismiss: () => setState(() {
                            _rerankTestSuccess = null;
                            _rerankTestResult = null;
                            _rerankTestDetails = null;
                          }),
                        ),
                        const SizedBox(height: 12),

                        Align(
                          alignment: Alignment.centerRight,
                          child: ElevatedButton(
                            onPressed: () async {
                              final messenger = ScaffoldMessenger.of(context);
                              try {
                                await settings.updateEmbeddingConfig(
                                  baseUrl:
                                      _embeddingBaseUrlController.text.trim(),
                                  model: _embeddingModelController.text.trim(),
                                  apiKey:
                                      _embeddingApiKeyController.text.trim(),
                                );
                                await settings.updateRerankConfig(
                                  endpoint:
                                      _rerankEndpointController.text.trim(),
                                  model: _rerankModelController.text.trim(),
                                );
                                messenger.showSnackBar(const SnackBar(
                                    content:
                                        Text("Vector & Rerank settings saved"),
                                    backgroundColor: Colors.green));
                              } catch (e) {
                                messenger.showSnackBar(SnackBar(
                                    content: Text("Error: $e"),
                                    backgroundColor: Colors.red));
                              }
                            },
                            child: const Text("Save Vector Settings"),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),

        const SizedBox(height: 16),

        // ── S1 Fast Decision & Classifier Gateway ──
        _Section(
          title: "S1 Fast Decision Gateway (Optional)",
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _RowToggle(
                    title: "Enable S1 Semantic Classifier",
                    subtitle:
                        "Off = Tier 0 Local (0ms, 100% offline regex). On = S1 Gateway daemon (ONNX) or custom endpoint for ambiguous text",
                    value: settings.s1Enabled,
                    onChanged: (v) async {
                      await settings.updateS1Config(enabled: v);
                    },
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _s1EndpointController,
                    style: const TextStyle(fontSize: 12),
                    decoration: const InputDecoration(
                      labelText: "S1 Endpoint URL",
                      hintText: "e.g. http://127.0.0.1:8299/v1/systemone",
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _s1ModelController,
                          style: const TextStyle(fontSize: 12),
                          decoration: const InputDecoration(
                            labelText: "S1 Model Alias",
                            hintText: "e.g. default, nli-xsmall",
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _s1ApiKeyController,
                          obscureText: _obscureS1Key,
                          style: const TextStyle(fontSize: 12),
                          decoration: InputDecoration(
                            labelText: "API Key (optional)",
                            isDense: true,
                            border: const OutlineInputBorder(),
                            suffixIcon: IconButton(
                              icon: Icon(
                                _obscureS1Key
                                    ? Icons.visibility
                                    : Icons.visibility_off,
                                size: 15,
                              ),
                              onPressed: () => setState(
                                  () => _obscureS1Key = !_obscureS1Key),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: _isTestingS1 ? null : _testS1Classifier,
                        icon: _isTestingS1
                            ? const SizedBox(
                                width: 12,
                                height: 12,
                                child: CircularProgressIndicator(strokeWidth: 1.5),
                              )
                            : const Icon(Icons.flash_on_rounded, size: 14),
                        label: Text(
                          _isTestingS1 ? "Testing S1..." : "Test S1 Endpoint",
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                        ),
                      ),
                      const Spacer(),
                      ElevatedButton(
                        onPressed: () async {
                          final messenger = ScaffoldMessenger.of(context);
                          try {
                            await settings.updateS1Config(
                              endpoint: _s1EndpointController.text.trim(),
                              model: _s1ModelController.text.trim(),
                              apiKey: _s1ApiKeyController.text.trim(),
                            );
                            messenger.showSnackBar(const SnackBar(
                              content: Text("S1 Gateway configuration saved"),
                              backgroundColor: Colors.green,
                            ));
                          } catch (e) {
                            messenger.showSnackBar(SnackBar(
                              content: Text("Error saving S1: $e"),
                              backgroundColor: Colors.red,
                            ));
                          }
                        },
                        child: const Text("Save S1 Config"),
                      ),
                    ],
                  ),
                  _buildStatusBanner(
                    isLoading: _isTestingS1,
                    success: _s1TestSuccess,
                    message: _s1TestResult,
                    details: _s1TestDetails,
                    onDismiss: () => setState(() {
                      _s1TestSuccess = null;
                      _s1TestResult = null;
                      _s1TestDetails = null;
                    }),
                  ),
                ],
              ),
            ),
          ],
        ),

        const SizedBox(height: 16),

        _PromptsSection(settings: settings),
      ],
    );
  }
}

class _PromptsSection extends StatelessWidget {
  const _PromptsSection({required this.settings});
  final SettingsProvider settings;

  @override
  Widget build(BuildContext context) {
    final prompts = settings.promptList;
    return _Section(title: 'Prompts', children: [
      if (prompts.isEmpty)
        const Padding(
          padding: EdgeInsets.all(14),
          child: Text('No prompts configured.',
              style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary)),
        )
      else
        ...prompts.map((p) => _PromptRow(prompt: p)),
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
        child: Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => _showPromptDialog(context, null),
            icon: const Icon(Icons.add, size: 16),
            label: const Text('Add Prompt', style: TextStyle(fontSize: 12.5)),
          ),
        ),
      ),
    ]);
  }
}

class _PromptRow extends StatelessWidget {
  const _PromptRow({required this.prompt});
  final PromptConfig prompt;

  @override
  Widget build(BuildContext context) {
    final settings = context.read<SettingsProvider>();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(prompt.name,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w500)),
                Text(prompt.prompt,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 11, color: AppTheme.textSecondary)),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.edit, size: 16),
            tooltip: 'Edit',
            onPressed: () => _showPromptDialog(context, prompt),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, size: 16),
            tooltip: 'Delete',
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              try {
                await settings.deletePrompt(prompt.name);
              } catch (e) {
                messenger.showSnackBar(SnackBar(
                    content: Text('Failed: $e'), backgroundColor: Colors.red));
              }
            },
          ),
          Column(
            children: [
              const Text('On', style: TextStyle(fontSize: 10)),
              CompactSwitch(
                value: prompt.enabled,
                onChanged: (v) => settings.togglePromptEnabled(prompt.name, v),
              ),
            ],
          ),
          const SizedBox(width: 6),
          Column(
            children: [
              const Text('Main', style: TextStyle(fontSize: 10)),
              CompactSwitch(
                value: prompt.mainDisplay,
                onChanged: (v) =>
                    settings.togglePromptMainDisplay(prompt.name, v),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

Future<void> _showPromptDialog(
    BuildContext context, PromptConfig? existing) async {
  final settings = context.read<SettingsProvider>();
  final nameController = TextEditingController(text: existing?.name ?? '');
  final promptController = TextEditingController(text: existing?.prompt ?? '');
  String responseType = existing?.responseType ?? 'string';

  await showDialog<void>(
    context: context,
    builder: (dialogCtx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        title: Text(existing == null ? 'Add Prompt' : 'Edit Prompt',
            style: const TextStyle(fontSize: 16)),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameController,
                enabled: existing == null,
                decoration: const InputDecoration(
                    labelText: 'Name',
                    isDense: true,
                    border: OutlineInputBorder()),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: promptController,
                maxLines: 3,
                decoration: const InputDecoration(
                    labelText: 'Prompt Text',
                    isDense: true,
                    border: OutlineInputBorder()),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: ['string', 'array', 'number'].map((type) {
                  return ChoiceChip(
                    label: Text(type, style: const TextStyle(fontSize: 12)),
                    selected: responseType == type,
                    onSelected: (s) {
                      if (s) setDialogState(() => responseType = type);
                    },
                  );
                }).toList(),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(dialogCtx);
              try {
                if (existing == null) {
                  await settings.addPrompt(PromptConfig(
                    name: nameController.text.trim(),
                    prompt: promptController.text,
                    responseType: responseType,
                  ));
                } else {
                  await settings.updatePrompt(
                    existing.name,
                    PromptConfig(
                      name: existing.name,
                      enabled: existing.enabled,
                      prompt: promptController.text,
                      responseType: responseType,
                    ),
                  );
                }
                if (dialogCtx.mounted) Navigator.pop(dialogCtx);
                messenger.showSnackBar(SnackBar(
                    content: Text(
                        existing == null ? 'Prompt added' : 'Prompt updated'),
                    backgroundColor: Colors.green));
              } catch (e) {
                messenger.showSnackBar(SnackBar(
                    content: Text('Failed: $e'), backgroundColor: Colors.red));
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
}

// ─────────────────────────── History & Data pane ───────────────────────────

class _DataPane extends StatefulWidget {
  const _DataPane();

  @override
  State<_DataPane> createState() => _DataPaneState();
}

class _DataPaneState extends State<_DataPane> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final cp = context.watch<ClipboardProvider>();

    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
      children: [
        _Section(title: 'History Limit', children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        cp.historyLimit == 0
                            ? 'Unlimited history'
                            : 'Keep the newest ${cp.historyLimit} clips; older clips are deleted',
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w500),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(
                        color: Theme.of(context).brightness == Brightness.dark
                            ? AppTheme.surfaceElevatedDark
                            : AppTheme.borderLight,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                          cp.historyLimit == 0 ? '∞' : '${cp.historyLimit}',
                          style: const TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [100, 250, 500, 1000, 2500, 0].map((preset) {
                    return ChoiceChip(
                      label: Text(preset == 0 ? '∞' : '$preset',
                          style: const TextStyle(fontSize: 12)),
                      selected: cp.historyLimit == preset,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => cp.setHistoryLimit(preset),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ]),
        _Section(title: 'Retention', children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  cp.retentionDays == 0
                      ? 'Disabled (keep clipboard history forever)'
                      : 'Auto-delete items older than ${cp.retentionDays} days on startup',
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [0, 7, 30, 90, 180, 365].map((preset) {
                    return ChoiceChip(
                      label: Text(preset == 0 ? 'Off' : '$preset d',
                          style: const TextStyle(fontSize: 12)),
                      selected: cp.retentionDays == preset,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) async {
                        final messenger = ScaffoldMessenger.of(context);
                        try {
                          await cp.setRetentionDays(preset);
                          if (preset > 0) {
                            messenger.showSnackBar(SnackBar(
                                content: Text('Retention set to $preset days'),
                                backgroundColor: Colors.green));
                          }
                        } catch (e) {
                          messenger.showSnackBar(SnackBar(
                              content: Text('Failed to set retention: $e'),
                              backgroundColor: Colors.red));
                        }
                      },
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ]),
        _Section(title: 'Maintenance', children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.file_download, size: 16),
                  label: const Text('Export to JSON',
                      style: TextStyle(fontSize: 12.5)),
                  onPressed: _busy ? null : () => _doExport(cp),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.file_upload, size: 16),
                  label: const Text('Import from JSON',
                      style: TextStyle(fontSize: 12.5)),
                  onPressed: _busy ? null : () => _doImport(),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.cleaning_services, size: 16),
                  label: const Text('Remove Duplicates',
                      style: TextStyle(fontSize: 12.5)),
                  onPressed: _busy ? null : () => _doDedup(),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
                  label: const Text('Clean & Cluster History',
                      style: TextStyle(fontSize: 12.5)),
                  onPressed: _busy
                      ? null
                      : () =>
                          HistoryCleanupWizard.show(context),
                ),
              ],
            ),
          ),
        ]),
        _Section(title: 'Developer Tools', children: [
          Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Local HTTP API & Interactive Docs',
                  style: TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                const Text(
                  'ClipboardApp exposes a local REST API at 127.0.0.1:8099 via PocketBase. '
                  'Use the interactive Scalar API Reference to explore endpoints, search clipboard '
                  'history, and integrate with Raycast, CLI tools, or AI agents.',
                  style: TextStyle(
                      fontSize: 11.5, color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  icon: const Icon(Icons.api_rounded, size: 16),
                  label: const Text('Open API Docs (Scalar)',
                      style: TextStyle(fontSize: 12.5)),
                  onPressed: () async {
                    final uri = Uri.parse('http://127.0.0.1:8099/docs');
                    try {
                      await Process.run('open', [uri.toString()]);
                    } catch (_) {}
                  },
                ),
              ],
            ),
          ),
        ]),
      ],
    );
  }

  Future<void> _doDedup() async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final cp = context.read<ClipboardProvider>();
      final removed = await cp.pocketBaseService.deduplicateHistory();
      await cp.refresh();
      messenger.showSnackBar(SnackBar(
        content: Text(removed > 0
            ? 'Removed $removed duplicate${removed == 1 ? '' : 's'}'
            : 'No duplicates found'),
        backgroundColor:
            removed > 0 ? AppTheme.emeraldColor : AppTheme.iconMutedDark,
      ));
    } catch (e) {
      messenger.showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _doExport(ClipboardProvider cp) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final service = ExportImportService(cp.pocketBaseService);
      // The settings engine has no TodoProvider, so read the tasks from the
      // service directly; a failure here must not block the clip export.
      List<TodoItem> todos = const [];
      try {
        todos = await cp.pocketBaseService.getTodos();
      } catch (e) {
        debugPrint('⚠️ Could not read todos for export: $e');
      }
      final path = await service.exportToFile(cp.items, cp.tags, todos: todos);
      if (path != null) {
        messenger.showSnackBar(SnackBar(
            content: Text('Exported ${cp.items.length} items, '
                '${todos.length} todos to file'),
            backgroundColor: Colors.green));
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text('Export failed: $e'), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _doImport() async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final cp = context.read<ClipboardProvider>();
      final service = ExportImportService(cp.pocketBaseService);
      final result = await service.importFromFile();
      await cp.refresh();
      messenger.showSnackBar(SnackBar(
        content: Text('Imported ${result.imported} items, '
            '${result.todosImported} todos'
            '${result.errors.isNotEmpty ? ' (${result.errors.length} errors)' : ''}'),
        backgroundColor: result.errors.isEmpty ? Colors.green : Colors.orange,
      ));
    } catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text('Import failed: $e'), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

/// Always-visible clipboard counters in the Settings sidebar.
///
/// Lives in the sidebar rather than a pane footer so the numbers stay on screen
/// while switching panes. Values describe the history currently held in memory
/// (bounded by the in-memory history limit), not all-time totals.
class _SidebarStats extends StatefulWidget {
  const _SidebarStats();

  @override
  State<_SidebarStats> createState() => _SidebarStatsState();
}

class _SidebarStatsState extends State<_SidebarStats> {
  late Future<Map<String, int>> _stats;
  String? _lastFavoritesTagId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final cp = context.read<ClipboardProvider>();
    _lastFavoritesTagId = cp.favoritesTagId;
    _stats = cp.pocketBaseService.getSidebarStats(
      favoritesTagId: cp.favoritesTagId,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cp = context.watch<ClipboardProvider>();
    if (_lastFavoritesTagId != cp.favoritesTagId) {
      _lastFavoritesTagId = cp.favoritesTagId;
      _stats = cp.pocketBaseService.getSidebarStats(
        favoritesTagId: cp.favoritesTagId,
      );
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return FutureBuilder<Map<String, int>>(
      future: _stats,
      builder: (context, snapshot) {
        final stats = snapshot.data;
        final globalLabel = stats == null ? 'Loading global counts…' :
            'Database-wide clipboard counts';
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Tooltip(
                message: 'Counts are queried from the entire PocketBase clipboard collection.',
                child: Text(
                  'STATISTICS',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              _SidebarStatRow(
                icon: Icons.content_copy_outlined,
                label: 'Items',
                value: stats?['total'] ?? 0,
                isDark: isDark,
                tooltip: globalLabel,
              ),
              _SidebarStatRow(
                icon: Icons.copy_all_outlined,
                label: 'Copies',
                value: stats?['copies'] ?? 0,
                isDark: isDark,
                tooltip: 'All copy events across the full database',
              ),
              _SidebarStatRow(
                icon: Icons.star_outline,
                label: 'Favorites',
                value: stats?['favorites'] ?? 0,
                isDark: isDark,
                tooltip: 'Favorited items across the full database',
              ),
              _SidebarStatRow(
                icon: Icons.auto_awesome_outlined,
                label: 'AI analyzed',
                value: stats?['aiAnalyzed'] ?? 0,
                isDark: isDark,
                tooltip: 'AI-analyzed items across the full database',
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SidebarStatRow extends StatelessWidget {
  const _SidebarStatRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.isDark,
    required this.tooltip,
  });

  final IconData icon;
  final String label;
  final int value;
  final bool isDark;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Icon(icon, size: 13, color: AppTheme.primaryColor),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppTheme.textSecondary,
                ),
              ),
            ),
            Text(
              '$value',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: isDark ? AppTheme.textBright : AppTheme.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────── Shortcuts pane ───────────────────────────

class _ShortcutsPane extends StatelessWidget {
  const _ShortcutsPane();

  Future<void> _recordToggle(
      BuildContext context, ShortcutService shortcuts) async {
    final chord = await showDialog<_Chord>(
      context: context,
      builder: (_) => const _ChordRecorderDialog(
        title: 'Open / hide panel',
        hint: 'Press the new combination. At least one modifier is required.',
        captureKey: true,
      ),
    );
    if (chord == null) return;
    await shortcuts.updateBindings(
      toggleKeyId: chord.keyId,
      toggleModifiers: chord.modifiers,
    );
  }

  Future<void> _recordQuickPaste(
      BuildContext context, ShortcutService shortcuts) async {
    final chord = await showDialog<_Chord>(
      context: context,
      builder: (_) => const _ChordRecorderDialog(
        title: 'Quick paste',
        hint: 'Press any key with the modifiers you want. The digit 1–9 is '
            'fixed; only the modifiers are used.',
        captureKey: false,
      ),
    );
    if (chord == null) return;
    await shortcuts.updateBindings(quickModifiers: chord.modifiers);
  }

  @override
  Widget build(BuildContext context) {
    final shortcuts = context.watch<ShortcutService>();
    final active = shortcuts.shortcutsActive;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
      children: [
        _Section(title: 'Global Shortcuts', children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _bindingRow(
                  context,
                  'Open / hide panel',
                  shortcuts.toggleShortcutLabel,
                  () => _recordToggle(context, shortcuts),
                ),
                _bindingRow(
                  context,
                  'Quick paste item 1–9',
                  shortcuts.quickPasteShortcutLabel,
                  () => _recordQuickPaste(context, shortcuts),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: (active ? Colors.green : Colors.orange)
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        active ? Icons.check_circle : Icons.info_outline,
                        size: 14,
                        color: active ? Colors.green : Colors.orange,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          shortcuts.displayStatusMessage,
                          style: TextStyle(
                              fontSize: 11.5,
                              color: active
                                  ? Colors.green.shade700
                                  : Colors.orange.shade900),
                        ),
                      ),
                    ],
                  ),
                ),
                if (shortcuts.collisions.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  const Text('Collisions',
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textSecondary)),
                  ...shortcuts.collisions.map((c) => Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text('• $c',
                            style: const TextStyle(
                                color: Colors.orange, fontSize: 11)),
                      )),
                ],
                const SizedBox(height: 6),
                TextButton.icon(
                  onPressed: () => shortcuts.resetToDefaults(),
                  icon: const Icon(Icons.restart_alt, size: 15),
                  label: const Text('Reset to Option + V / 1–9',
                      style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
        ]),
        const SizedBox(height: 16),
        _Section(title: 'In-App Shortcuts', children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Column(
              children: [
                _kvRow(context, 'Copy item 1–9 (panel focused)', '⌘ + 1–9'),
                _kvRow(context, 'Smart command bar', '⌘ + K'),
                _kvRow(context, 'Open settings', '⌘ + ,'),
                _kvRow(context, 'Hide panel / exit selection', 'Esc'),
              ],
            ),
          ),
        ]),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: isDark
                ? AppTheme.surfaceElevatedDark
                : AppTheme.borderLight.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Text(
            'The panel opens with your toggle chord from anywhere. macOS has no '
            'public list of other apps’ shortcuts, so a combination is only '
            'reported as taken when the system refuses to register it. '
            'Option + digit becomes ¡™£¢∞§¶•ª in other apps while active.',
            style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
          ),
        ),
      ],
    );
  }

  Widget _bindingRow(
    BuildContext context,
    String key,
    String value,
    VoidCallback onRecord,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
              child: Text(key,
                  style: const TextStyle(
                      fontSize: 12.5, color: AppTheme.textSecondary))),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.dark
                  ? AppTheme.surfaceElevatedDark
                  : AppTheme.borderLight,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Text(value,
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600)),
          ),
          const SizedBox(width: 6),
          TextButton(
            onPressed: onRecord,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 28),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              visualDensity: VisualDensity.compact,
            ),
            child: const Text('Record…', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _kvRow(BuildContext context, String key, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
              child: Text(key,
                  style: const TextStyle(
                      fontSize: 12.5, color: AppTheme.textSecondary))),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.dark
                  ? AppTheme.surfaceElevatedDark
                  : AppTheme.borderLight,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Text(value,
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}

class _Chord {
  const _Chord(this.keyId, this.modifiers);

  final int keyId;
  final List<HotKeyModifier> modifiers;
}

/// Captures a key combination. Auto-saves when a valid combo is pressed.
/// Escape (with no modifiers) cancels.
class _ChordRecorderDialog extends StatefulWidget {
  const _ChordRecorderDialog({
    required this.title,
    required this.hint,
    required this.captureKey,
  });

  final String title;
  final String hint;
  final bool captureKey;

  @override
  State<_ChordRecorderDialog> createState() => _ChordRecorderDialogState();
}

class _ChordRecorderDialogState extends State<_ChordRecorderDialog> {
  final FocusNode _focus = FocusNode(debugLabel: 'shortcut-recorder');
  List<HotKeyModifier> _modifiers = const [];
  LogicalKeyboardKey? _key;
  String? _error;

  static final Set<LogicalKeyboardKey> _modifierKeys = {
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.metaRight,
    LogicalKeyboardKey.capsLock,
    LogicalKeyboardKey.fn,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  List<HotKeyModifier> _currentModifiers() {
    final keyboard = HardwareKeyboard.instance;
    return [
      if (keyboard.isMetaPressed) HotKeyModifier.meta,
      if (keyboard.isControlPressed) HotKeyModifier.control,
      if (keyboard.isShiftPressed) HotKeyModifier.shift,
      if (keyboard.isAltPressed) HotKeyModifier.alt,
    ];
  }

  void _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) return;
    final key = event.logicalKey;
    final modifiers = _currentModifiers();

    if (_modifierKeys.contains(key)) {
      setState(() {
        _modifiers = modifiers;
        _error = null;
      });
      return;
    }

    if (modifiers.isEmpty) {
      if (key == LogicalKeyboardKey.escape) {
        Navigator.of(context).pop();
        return;
      }
      setState(() => _error = 'Add at least one modifier (⌘ ⌃ ⌥ ⇧).');
      return;
    }

    if (widget.captureKey && !ShortcutService.supportsKey(key)) {
      setState(() => _error =
          '${ShortcutService.keyLabel(key)} is not supported. Use A–Z, 0–9, '
          'Space, Return, Tab or Escape.');
      return;
    }

    Navigator.of(context).pop(
      _Chord(widget.captureKey ? key.keyId : 0, modifiers),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preview = [
      if (_modifiers.isNotEmpty) ShortcutService.modifierLabel(_modifiers),
      if (_key != null)
        ShortcutService.keyLabel(_key!),
    ].join(' + ');

    return AlertDialog(
      title: Text('Record ${widget.title}'),
      content: KeyboardListener(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.hint,
                style: const TextStyle(
                    fontSize: 12, color: AppTheme.textSecondary)),
            const SizedBox(height: 14),
            Center(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                decoration: BoxDecoration(
                  border: Border.all(color: AppTheme.coralColor),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  preview.isEmpty ? 'Waiting for keys…' : preview,
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!,
                  style: const TextStyle(color: Colors.orange, fontSize: 12)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
