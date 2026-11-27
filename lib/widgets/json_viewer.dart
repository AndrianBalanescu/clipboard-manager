import 'package:flutter/material.dart';
import '../utils/theme.dart';
import 'package:flutter/services.dart';
import 'dart:convert';

class JsonViewer extends StatelessWidget {
  final dynamic jsonData;

  const JsonViewer({super.key, required this.jsonData});

  String _formatJson(dynamic data) {
    try {
      if (data == null) return '';
      if (data is String) {
        // Try to parse and format if it's a JSON string
        try {
          final decoded = jsonDecode(data);
          const encoder = JsonEncoder.withIndent('  ');
          return encoder.convert(decoded);
        } catch (e) {
          return data;
        }
      } else {
        const encoder = JsonEncoder.withIndent('  ');
        return encoder.convert(data);
      }
    } catch (e) {
      return data.toString();
    }
  }

  bool _isEmpty(dynamic data) {
    if (data == null) return true;
    if (data is String) return data.isEmpty;
    if (data is Map) return data.isEmpty;
    if (data is List) return data.isEmpty;
    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (_isEmpty(jsonData)) {
      return const SizedBox.shrink();
    }

    final formattedJson = _formatJson(jsonData);
    if (formattedJson.isEmpty) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Card(
      elevation: 2,
      color: isDark ? AppTheme.baseDark : AppTheme.surfaceLight,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.code, size: 20, color: AppTheme.emeraldColor),
                const SizedBox(width: 8),
                Text(
                  'JSON Content',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: isDark ? AppTheme.textBright : const Color(0xFF2A2A30),
                  ),
                ),
                const Spacer(),
                IconButton(
                  icon: Icon(Icons.copy, size: 18,
                      color: isDark ? Colors.green.shade300 : Colors.green.shade700),
                  onPressed: () {
                    // Copy JSON to clipboard
                    Clipboard.setData(ClipboardData(text: formattedJson));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('JSON copied to clipboard'),
                        duration: Duration(seconds: 2),
                      ),
                    );
                  },
                  tooltip: 'Copy JSON',
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 400),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                // Match the dark-mode code block surface instead of the old
                // light-gray (textBright) box; keeps tokens readable and
                // consistent with CodeBlockPreview.
                color: isDark ? const Color(0xFF1B1B1F) : const Color(0xFFF6F8FA),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: Colors.green.shade700.withValues(alpha: 0.3), width: 1),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SingleChildScrollView(
                  scrollDirection: Axis.vertical,
                  child: SelectableText(
                    formattedJson,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                      // greenAccent on the old light-gray box was
                      // unreadable; use the readable emerald tint instead.
                      color: isDark ? const Color(0xFF9CCFB4) : Colors.green.shade800,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
