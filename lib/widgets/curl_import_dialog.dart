import 'dart:async';

import 'package:flutter/material.dart';

import '../providers/settings_provider.dart';
import '../utils/curl_parser.dart';
import '../utils/theme.dart';

/// Paste-a-cURL-command importer for OpenAI-compatible endpoints.
///
/// Reads the endpoint URL, bearer token and model straight out of the command
/// so the provider can be configured in one paste instead of four fields.
Future<void> showCurlImportDialog(
  BuildContext context, {
  required SettingsProvider settings,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _CurlImportDialog(settings: settings),
  );
}

class _CurlImportDialog extends StatefulWidget {
  const _CurlImportDialog({required this.settings});
  final SettingsProvider settings;

  @override
  State<_CurlImportDialog> createState() => _CurlImportDialogState();
}

class _CurlImportDialogState extends State<_CurlImportDialog> {
  final _controller = TextEditingController();
  Timer? _debounce;

  CurlImport? _parsed;
  String? _error;
  bool _applyModel = true;
  bool _applying = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_scheduleParse);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _scheduleParse() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 180), _parse);
  }

  void _parse() {
    final text = _controller.text;
    if (text.trim().isEmpty) {
      setState(() {
        _parsed = null;
        _error = null;
      });
      return;
    }
    final result = CurlParser.parse(text);
    setState(() {
      _parsed = result;
      _error = result == null
          ? 'No http(s) URL found — paste the full curl command.'
          : null;
      _applyModel = result?.model != null;
    });
  }

  Future<void> _apply() async {
    final parsed = _parsed;
    if (parsed == null) return;
    setState(() => _applying = true);

    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.settings.setAiProvider('custom');
      await widget.settings.setAiBaseUrl(parsed.baseUrl);
      if (parsed.bearerToken.isNotEmpty) {
        await widget.settings.setAiApiKey(parsed.bearerToken);
      }
      if (_applyModel && (parsed.model?.isNotEmpty ?? false)) {
        await widget.settings.setSelectedModel(parsed.model!);
      }
      // Refresh the visible fields in the parent pane.
      await widget.settings.fetchModelsForCurrentEndpoint();

      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(SnackBar(
        content: Text(
          'Imported ${parsed.baseUrl}'
          '${parsed.model == null ? '' : ' · model ${parsed.model}'}',
        ),
        backgroundColor: Colors.green,
      ));
    } catch (e) {
      messenger.showSnackBar(SnackBar(
        content: Text('Import failed: $e'),
        backgroundColor: Colors.red,
      ));
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final parsed = _parsed;

    return Dialog(
      alignment: Alignment.center,
      insetPadding: const EdgeInsets.all(60),
      backgroundColor: isDark ? AppTheme.baseDark : AppTheme.surfaceLight,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: SizedBox(
        width: 640,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.code_rounded,
                      size: 16, color: AppTheme.primaryColor),
                  const SizedBox(width: 8),
                  const Text(
                    'Import from cURL',
                    style:
                        TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  IconButton(
                    iconSize: 17,
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Paste any OpenAI-compatible curl command — the URL, bearer '
                'token and model are extracted automatically.',
                style: TextStyle(
                    fontSize: 11.5, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _controller,
                maxLines: 8,
                minLines: 6,
                style: const TextStyle(
                    fontSize: 11.5, fontFamily: 'monospace'),
                decoration: const InputDecoration(
                  hintText: "curl 'http://host:20590/v1/chat/completions' \\\n"
                      "  -H 'Authorization: Bearer ...' \\\n"
                      "  --data-raw '{\"model\":\"...\",\"messages\":[...]}'",
                  isDense: true,
                  border: OutlineInputBorder(),
                  contentPadding: EdgeInsets.all(10),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: const TextStyle(
                      fontSize: 11, color: Colors.redAccent),
                ),
              ],
              if (parsed != null) ...[
                const SizedBox(height: 12),
                _PreviewRow(
                    label: 'Base URL', value: parsed.baseUrl, isDark: isDark),
                _PreviewRow(
                    label: 'Method',
                    value: parsed.method,
                    isDark: isDark),
                _PreviewRow(
                    label: 'API key',
                    value: parsed.bearerToken.isEmpty
                        ? '(none found)'
                        : '${parsed.bearerToken.length} chars '
                            '· ${parsed.bearerToken.substring(0, parsed.bearerToken.length > 8 ? 4 : parsed.bearerToken.length)}…',
                    isDark: isDark),
                _PreviewRow(
                    label: 'Model',
                    value: parsed.model ?? '(not in --data-raw)',
                    isDark: isDark),
                if (parsed.headers.isNotEmpty)
                  _PreviewRow(
                      label: 'Headers',
                      value: '${parsed.headers.length} extracted',
                      isDark: isDark),
                if (parsed.model != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: Checkbox(
                            value: _applyModel,
                            onChanged: (v) => setState(
                                () => _applyModel = v ?? false),
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Set "${parsed.model}" as the primary model',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
              ],
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    child: const Text('Cancel',
                        style: TextStyle(fontSize: 12)),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: parsed == null || _applying ? null : _apply,
                    icon: _applying
                        ? const SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.download_rounded, size: 14),
                    label: Text(
                        _applying ? 'Importing…' : 'Apply configuration',
                        style: const TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PreviewRow extends StatelessWidget {
  const _PreviewRow({
    required this.label,
    required this.value,
    required this.isDark,
  });

  final String label;
  final String value;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 78,
            child: Text(
              label,
              style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textSecondary),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 11.5,
                fontFamily: 'monospace',
                color: isDark ? AppTheme.textBright : AppTheme.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
