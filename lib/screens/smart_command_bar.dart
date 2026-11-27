import 'package:provider/provider.dart';
import 'package:flutter/material.dart';
import '../providers/clipboard_provider.dart';
import '../utils/theme.dart';

/// Smart Command Bar: natural language batch operations over clipboard history.
///
/// Parses simple intents like:
/// - "show code" → filters to CODE category
/// - "from terminal" → filters to Terminal-sourced items
/// - "code from terminal" → combined filters
/// - "clear filter" → resets all advanced filters
class SmartCommandBar {
  const SmartCommandBar._();

  /// Opens the command bar as a centered dialog.
  static Future<void> show(BuildContext context) {
    return showDialog(
      context: context,
      builder: (ctx) => const SmartCommandDialog(),
    );
  }
}

class SmartCommandDialog extends StatefulWidget {
  const SmartCommandDialog({super.key});

  @override
  State<SmartCommandDialog> createState() => _SmartCommandDialogState();
}

class _SmartCommandDialogState extends State<SmartCommandDialog> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusNode.requestFocus());
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _execute(String raw) {
    final provider = context.read<ClipboardProvider>();
    final q = raw.toLowerCase().trim();
    if (q.isEmpty) {
      Navigator.of(context).pop();
      return;
    }

    if (q.contains('clear') || q.contains('reset') || q.contains('all items')) {
      provider.setFilterTriageCategory(null);
      provider.setFilterSourceApp(null);
      provider.setFilterTagId(null);
      provider.setFilterContentType(ContentTypeFilter.all);
      _done();
      return;
    }

    // Category (word-boundary matching to avoid false positives like "key" in "keyboard")
    if (RegExp(r'\bcode\b').hasMatch(q) || RegExp(r'\bsnippet').hasMatch(q)) {
      provider.setFilterTriageCategory('CODE');
    } else if (RegExp(r'\blink').hasMatch(q) || RegExp(r'\burl').hasMatch(q)) {
      provider.setFilterTriageCategory('URL');
    } else if (RegExp(r'\bsecret\b').hasMatch(q) || RegExp(r'\bpassword\b').hasMatch(q) || RegExp(r'\bcredential\b').hasMatch(q) || RegExp(r'\bapi[-\s]?key\b').hasMatch(q)) {
      provider.setFilterTriageCategory('CREDENTIAL');
    } else if (RegExp(r'\bjson\b').hasMatch(q) || RegExp(r'\bdata\b').hasMatch(q) || RegExp(r'\byaml\b').hasMatch(q)) {
      provider.setFilterTriageCategory('DATA');
    } else if (RegExp(r'\btext\b').hasMatch(q) || RegExp(r'\bnote').hasMatch(q) || RegExp(r'\bprose\b').hasMatch(q) || RegExp(r'\bemail').hasMatch(q)) {
      provider.setFilterTriageCategory('PROSE');
    } else if (RegExp(r'\btemp\b').hasMatch(q) || RegExp(r'\botp\b').hasMatch(q) || RegExp(r'\btransient\b').hasMatch(q) || RegExp(r'\bone[- ]?time').hasMatch(q)) {
      provider.setFilterTriageCategory('TRANSIENT');
    }

    // Source app (canonical app-name table, word-stem matching)
    if (RegExp(r'\bterminal\b').hasMatch(q) || RegExp(r'\bshell\b').hasMatch(q) || RegExp(r'\bbash\b').hasMatch(q) || RegExp(r'\bzsh\b').hasMatch(q) || RegExp(r'\bfish\b').hasMatch(q)) {
      provider.setFilterSourceApp('terminal');
    } else if (RegExp(r'\bvs\s?code\b').hasMatch(q) || RegExp(r'\bvscode\b').hasMatch(q) || RegExp(r'\beditor').hasMatch(q) || RegExp(r'\bcursor\b').hasMatch(q) || RegExp(r'\bxcode\b').hasMatch(q) || RegExp(r'\bintellij\b').hasMatch(q) || RegExp(r'\bidea\b').hasMatch(q)) {
      provider.setFilterSourceApp('code');
    } else if (RegExp(r'\bchrome\b').hasMatch(q) || RegExp(r'\bsafari\b').hasMatch(q) || RegExp(r'\bbrowser').hasMatch(q) || RegExp(r'\bfirefox\b').hasMatch(q) || RegExp(r'\bbrave\b').hasMatch(q) || RegExp(r'\bedge\b').hasMatch(q)) {
      provider.setFilterSourceApp('chrome');
    } else if (RegExp(r'\biterm').hasMatch(q)) {
      provider.setFilterSourceApp('iterm');
    } else if (RegExp(r'\bwarp\b').hasMatch(q) || RegExp(r'\balacritty\b').hasMatch(q) || RegExp(r'\bhyper\b').hasMatch(q)) {
      provider.setFilterSourceApp('warp');
    }

    _done();
  }

  void _done() {
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final provider = context.watch<ClipboardProvider>();
    final activeCat = provider.filterTriageCategory;
    final activeApp = provider.filterSourceApp;
    final hasFilters = activeCat != null || activeApp != null;

    return Dialog(
      backgroundColor: isDark ? AppTheme.surfaceDark : Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.smart_toy_outlined, size: 18, color: AppTheme.primaryColor),
                const SizedBox(width: 8),
                Text('Smart Command',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white : Colors.black87)),
                const Spacer(),
                if (hasFilters)
                  TextButton(
                    onPressed: () {
                      provider.setFilterTriageCategory(null);
                      provider.setFilterSourceApp(null);
                      provider.setFilterTagId(null);
                      provider.setFilterContentType(ContentTypeFilter.all);
                    },
                    child: const Text('Reset', style: TextStyle(fontSize: 12)),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _controller,
              focusNode: _focusNode,
              style: TextStyle(fontSize: 13, color: isDark ? Colors.white : Colors.black87),
              decoration: InputDecoration(
                hintText: 'e.g. "code from terminal", "show secrets", "clear"',
                hintStyle: TextStyle(fontSize: 12, color: isDark ? Colors.white38 : Colors.grey),
                prefixIcon: Icon(Icons.search, size: 18,
                    color: isDark ? Colors.white38 : Colors.grey),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
                filled: true,
                fillColor: isDark ? AppTheme.cardDark : Colors.grey.shade100,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              ),
              onSubmitted: _execute,
            ),
            const SizedBox(height: 10),
            if (activeCat != null || activeApp != null)
              Wrap(
                spacing: 6,
                children: [
                  if (activeCat != null)
                    _chip('Category: $activeCat', onClear: () => provider.setFilterTriageCategory(null)),
                  if (activeApp != null)
                    _chip('Source: $activeApp', onClear: () => provider.setFilterSourceApp(null)),
                ],
              ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _done,
                  child: Text('Cancel',
                      style: TextStyle(fontSize: 13,
                          color: isDark ? Colors.white54 : Colors.grey)),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => _execute(_controller.text),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primaryColor,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                  ),
                  child: const Text('Apply', style: TextStyle(fontSize: 13)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, {required VoidCallback onClear}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InputChip(
      label: Text(label, style: const TextStyle(fontSize: 11)),
      avatar: const Icon(Icons.filter_alt, size: 12),
      onDeleted: onClear,
      backgroundColor: isDark ? AppTheme.cardDark : Colors.grey.shade100,
    );
  }
}
