import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/code_transform_service.dart';
import '../services/secret_redaction_service.dart';
import '../utils/theme.dart';

/// Modal dialog providing instant in-process developer transformations
class CodeTransformDialog extends StatefulWidget {
  final String initialContent;
  final String? title;

  const CodeTransformDialog({
    super.key,
    required this.initialContent,
    this.title,
  });

  static Future<void> show(BuildContext context, String content, {String? title}) {
    return showDialog(
      context: context,
      builder: (ctx) => CodeTransformDialog(
        initialContent: content,
        title: title,
      ),
    );
  }

  @override
  State<CodeTransformDialog> createState() => _CodeTransformDialogState();
}

class _CodeTransformDialogState extends State<CodeTransformDialog> {
  late String _currentContent;
  String _activeTab = 'original';
  String _output = '';
  String? _infoBanner;

  @override
  void initState() {
    super.initState();
    _currentContent = widget.initialContent;
    _analyzeAndSelectDefault();
  }

  void _analyzeAndSelectDefault() {
    final text = _currentContent.trim();
    final transforms = CodeTransformService.instance;
    if (transforms.isJsonLike(text)) {
      _transform('ts');
    } else if (transforms.isCurlLike(text)) {
      _transform('fetch');
    } else if (transforms.isJwtLike(text)) {
      _transform('jwt');
    } else if (transforms.isTimestampLike(text)) {
      _transform('timestamp');
    } else if (SecretRedactionService.instance.containsSensitiveSecrets(text)) {
      _transform('redact');
    } else {
      _output = _currentContent;
      _activeTab = 'original';
    }
  }

  void _transform(String tab) {
    setState(() {
      _activeTab = tab;
      _infoBanner = null;

      switch (tab) {
        case 'ts':
          _output = CodeTransformService.instance.jsonToTypeScript(_currentContent);
          break;
        case 'dart':
          _output = CodeTransformService.instance.jsonToDart(_currentContent);
          break;
        case 'sql':
          _output = CodeTransformService.instance.jsonToSql(_currentContent);
          break;
        case 'fetch':
          _output = CodeTransformService.instance.curlToFetch(_currentContent);
          break;
        case 'python':
          _output = CodeTransformService.instance.curlToPython(_currentContent);
          break;
        case 'jwt':
          final jwtData = CodeTransformService.instance.decodeJwt(_currentContent);
          if (jwtData != null) {
            _output = '// Decoded JWT Payload:\n${jwtData.entries.map((e) => '${e.key}: ${e.value}').join('\n')}';
          } else {
            _output = '// Invalid or malformed JWT token';
          }
          break;
        case 'timestamp':
          final ts = CodeTransformService.instance.formatEpochTimestamp(_currentContent);
          _output = ts ?? '// Not a recognized Unix timestamp';
          break;
        case 'redact':
          final count = SecretRedactionService.instance.countSecrets(_currentContent);
          _output = SecretRedactionService.instance.redactSecrets(_currentContent);
          _infoBanner = '🛡️ Redacted $count detected secret(s)';
          break;
        default:
          _output = _currentContent;
      }
    });
  }

  void _copyOutput() {
    Clipboard.setData(ClipboardData(text: _output));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Copied transform result to clipboard!'),
        duration: Duration(seconds: 2),
        backgroundColor: Colors.green,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final transforms = CodeTransformService.instance;
    // Only offer tabs that actually apply to this content. Showing "JWT Decode"
    // on plain prose produced a guaranteed "Invalid or malformed JWT token",
    // which is what made the dialog look broken on every clip.
    final isJson = transforms.isJsonLike(_currentContent);
    final isCurl = transforms.isCurlLike(_currentContent);
    final isJwt = transforms.isJwtLike(_currentContent);
    final isTimestamp = transforms.isTimestampLike(_currentContent);
    final hasSecrets = SecretRedactionService.instance.containsSensitiveSecrets(_currentContent);
    final showOriginal = !isJson && !isCurl && !isJwt && !isTimestamp && !hasSecrets;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      backgroundColor: isDark ? AppTheme.surfaceDark : AppTheme.surfaceLight,
      child: Container(
        width: 640,
        height: 520,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Row(
              children: [
                const Icon(Icons.code_rounded, size: 20, color: AppTheme.primaryColor),
                const SizedBox(width: 8),
                Text(
                  widget.title ?? 'Developer Super-Transform',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: isDark ? AppTheme.textBright : AppTheme.textPrimary,
                  ),
                ),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () => Navigator.of(context).pop(),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 10),

            // Tab action chips
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  if (showOriginal)
                    _buildTabChip('Original', 'original', Icons.text_snippet_outlined),
                  if (isJson) ...[
                    const SizedBox(width: 6),
                    _buildTabChip('TypeScript', 'ts', Icons.data_object),
                    const SizedBox(width: 6),
                    _buildTabChip('Dart Model', 'dart', Icons.flutter_dash),
                    const SizedBox(width: 6),
                    _buildTabChip('SQL Table', 'sql', Icons.table_chart_outlined),
                  ],
                  if (isCurl) ...[
                    const SizedBox(width: 6),
                    _buildTabChip('JS Fetch', 'fetch', Icons.javascript),
                    const SizedBox(width: 6),
                    _buildTabChip('Python Requests', 'python', Icons.terminal),
                  ],
                  if (isJwt) ...[
                    const SizedBox(width: 6),
                    _buildTabChip('JWT Decode', 'jwt', Icons.token_outlined),
                  ],
                  if (isTimestamp) ...[
                    const SizedBox(width: 6),
                    _buildTabChip('Timestamp', 'timestamp', Icons.schedule_rounded),
                  ],
                  if (hasSecrets) ...[
                    const SizedBox(width: 6),
                    _buildTabChip('Mask Secrets', 'redact', Icons.shield_outlined, isHighlight: true),
                  ],
                ],
              ),
            ),

            if (_infoBanner != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: AppTheme.primaryColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppTheme.primaryColor.withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: [
                    Text(
                      _infoBanner!,
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppTheme.primaryColor),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 10),

            // Code Output Area
            Expanded(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark ? AppTheme.baseDark : AppTheme.cardLight,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: isDark ? AppTheme.borderDark : AppTheme.borderLight),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    _output,
                    style: TextStyle(
                      fontSize: 12,
                      fontFamily: 'monospace',
                      color: isDark ? AppTheme.textBright : AppTheme.textPrimary,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
            ),

            const SizedBox(height: 12),

            // Bottom Actions
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Close'),
                ),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  onPressed: _copyOutput,
                  icon: const Icon(Icons.copy_rounded, size: 14),
                  label: const Text('Copy Result', style: TextStyle(fontSize: 12)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryColor,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabChip(String label, String tabKey, IconData icon, {bool isHighlight = false}) {
    final isSelected = _activeTab == tabKey;
    return InkWell(
      onTap: () => _transform(tabKey),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: isSelected
              ? (isHighlight ? Colors.amber.withValues(alpha: 0.25) : AppTheme.primaryColor.withValues(alpha: 0.2))
              : (isHighlight ? Colors.amber.withValues(alpha: 0.08) : Colors.transparent),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: isSelected
                ? (isHighlight ? Colors.amber : AppTheme.primaryColor)
                : (isHighlight ? Colors.amber.withValues(alpha: 0.4) : AppTheme.textSecondary.withValues(alpha: 0.25)),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 13,
              color: isSelected
                  ? (isHighlight ? Colors.amber.shade700 : AppTheme.primaryColor)
                  : (isHighlight ? Colors.amber.shade600 : AppTheme.textSecondary),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                color: isSelected
                    ? (isHighlight ? Colors.amber.shade700 : AppTheme.primaryColor)
                    : (isHighlight ? Colors.amber.shade600 : AppTheme.textSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
