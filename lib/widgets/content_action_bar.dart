import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../utils/content_type_detector.dart';
import '../utils/theme.dart';

/// Contextual action buttons based on detected content type.
///
/// URL → "Open in Browser"
/// Email → "Compose Email"
/// JSON → "Format / Validate"
/// Code → "Copy Without Fences" (strip markdown backticks)
/// FilePath → "Open File/Dir", "Reveal in Finder", "Open in VS Code", "Copy Paths"
/// Phone → "Call" / "Send SMS"
/// Plain → "Copy" (fallback)
class ContentActionBar extends StatelessWidget {
  final String content;
  final bool isDark;

  const ContentActionBar({
    super.key,
    required this.content,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final type = ContentTypeDetector.detect(content);
    final actions = <Widget>[];

    switch (type) {
      case ContentType.url:
        actions.addAll(_urlActions(context));
      case ContentType.email:
        actions.addAll(_emailActions(context));
      case ContentType.json:
        actions.addAll(_jsonActions(context));
      case ContentType.code:
        actions.addAll(_codeActions(context));
      case ContentType.filePath:
        actions.addAll(_filePathActions(context));
      case ContentType.plain:
        if (_isPhone(content.trim())) {
          actions.addAll(_phoneActions(context));
        }
    }

    if (actions.isEmpty) {
      actions.add(_copyAction(context));
    }

    return Container(
      decoration: isDark
          ? AppTheme.glassyDark(context)
          : AppTheme.glassyLight(context),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: actions),
      ),
    );
  }

  // ── URL actions ───────────────────────────────────────────────

  List<Widget> _urlActions(BuildContext context) => [
        _actionChip(
          icon: Icons.open_in_browser,
          label: 'Open in Browser',
          context: context,
          onTap: () => _launchUrl(context, Uri.parse(content.trim())),
        ),
        _copyAction(context),
      ];

  // ── Email actions ─────────────────────────────────────────────

  List<Widget> _emailActions(BuildContext context) => [
        _actionChip(
          icon: Icons.email,
          label: 'Compose Email',
          context: context,
          onTap: () => _launchUrl(
            context,
            Uri(scheme: 'mailto', path: content.trim()),
          ),
        ),
        _copyAction(context),
      ];

  // ── JSON actions ──────────────────────────────────────────────

  List<Widget> _jsonActions(BuildContext context) => [
        _actionChip(
          icon: Icons.format_align_left,
          label: 'Format JSON',
          context: context,
          onTap: () => _formatJson(context),
        ),
        _actionChip(
          icon: Icons.check_circle_outline,
          label: 'Validate JSON',
          context: context,
          onTap: () => _validateJson(context),
        ),
        _actionChip(
          icon: Icons.compress,
          label: 'Minify JSON',
          context: context,
          onTap: () => _minifyJson(context),
        ),
        _copyAction(context),
      ];

  // ── Code actions ──────────────────────────────────────────────

  List<Widget> _codeActions(BuildContext context) => [
        _actionChip(
          icon: Icons.content_copy,
          label: 'Copy Raw Code',
          context: context,
          onTap: () => _copyRawCode(context),
        ),
        _copyAction(context),
      ];

  // ── Phone actions ─────────────────────────────────────────────

  List<Widget> _phoneActions(BuildContext context) => [
        _actionChip(
          icon: Icons.call,
          label: 'Call',
          context: context,
          onTap: () => _launchUrl(
            context,
            Uri(scheme: 'tel', path: content.trim()),
          ),
        ),
        _actionChip(
          icon: Icons.message,
          label: 'Send SMS',
          context: context,
          onTap: () => _launchUrl(
            context,
            Uri(scheme: 'sms', path: content.trim()),
          ),
        ),
        _copyAction(context),
      ];

  // ── Helpers ───────────────────────────────────────────────────

  Widget _actionChip({
    required IconData icon,
    required String label,
    required BuildContext context,
    required VoidCallback onTap,
    bool dimmed = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: ActionChip(
        avatar: Icon(icon, size: 18),
        label: Text(label),
        backgroundColor: dimmed ? Colors.grey.withValues(alpha: 0.3) : null,
        onPressed: dimmed ? null : onTap,
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  Widget _copyAction(BuildContext context) => _actionChip(
        icon: Icons.copy,
        label: 'Copy',
        context: context,
        onTap: () {
          Clipboard.setData(ClipboardData(text: content));
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Copied to clipboard'),
              duration: Duration(seconds: 1),
            ),
          );
        },
      );

  // ── File path actions ─────────────────────────────────────────

  /// Extracts clean filesystem paths from the content, stripping any
  /// `file://` scheme prefix (Finder/Terminal multi-file copies may mix forms).
  List<String> _extractPaths(String text) => text
      .split(RegExp(r'\r?\n'))
      .map((l) => l.trim().replaceFirst(RegExp(r'^file://'), ''))
      .where((l) => l.isNotEmpty)
      .toList();

  List<Widget> _filePathActions(BuildContext context) {
    final paths = _extractPaths(content);
    // Dead paths must not break detection (Terminal-copied text paths stay
    // usable) — gate at ACTION time: dead paths get dimmed, disabled chips.
    final live = <bool>[
      for (final p in paths) p.startsWith('/') && File(p).existsSync(),
    ];
    final anyLive = live.any((v) => v);
    return [
      _actionChip(
        icon: Icons.open_in_new,
        label: paths.length > 1 ? 'Open ${paths.length} Items' : 'Open',
        dimmed: paths.isNotEmpty && !anyLive,
        context: context,
        onTap: () async {
          // Re-check at tap time: existence snapshot at chip-build time goes
          // stale (file may be deleted/created after render).
          for (var i = 0; i < paths.length; i++) {
            final p = paths[i];
            if (p.startsWith('/') && File(p).existsSync()) {
              await _launchUrl(context, Uri.file(p));
            }
          }
        },
      ),
      _actionChip(
        icon: Icons.find_in_page,
        label: 'Reveal in Finder',
        context: context,
        onTap: () {
          // Revealing the parent directory of the first path works on both
          // single files and directories (Finder selects the item).
          final first = paths.first;
          final parent =
              first.contains('/') ? first.substring(0, first.lastIndexOf('/')) : '/';
          if (Directory(parent).existsSync()) {
            _launchUrl(context, Uri.file(parent));
          } else {
            _showError(context, 'Folder no longer exists: $parent');
          }
        },
      ),
      _actionChip(
        icon: Icons.code,
        label: 'Open in Editor',
        context: context,
        // Skip directories: vscode://file/ on a folder opens the workspace
        // tree, which the user didn't ask for when clicking "Editor".
        dimmed: !anyFileLive(live, paths),
        onTap: () async {
          for (var i = 0; i < paths.length; i++) {
            final p = paths[i];
            final isFile =
                p.startsWith('/') && File(p).existsSync();
            if (isFile) await _launchUrl(context, editorUri(p));
          }
        },
      ),
      _actionChip(
        icon: Icons.copy,
        label: 'Copy Paths',
        context: context,
        onTap: () {
          Clipboard.setData(ClipboardData(text: paths.join('\n')));
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Paths copied'),
              duration: Duration(seconds: 1),
            ),
          );
        },
      ),
    ];
  }

  /// True when at least one path exists as a regular FILE (not directory).
  bool anyFileLive(List<bool> live, List<String> paths) {
    for (var i = 0; i < paths.length; i++) {
      final e = FileSystemEntity.typeSync(paths[i]);
      if (e == FileSystemEntityType.file) return true;
    }
    return false;
  }

  Uri editorUri(String p) => Uri(scheme: 'vscode', host: 'file', path: p);

  // ── Launch helpers ────────────────────────────────────────────

  Future<void> _launchUrl(BuildContext context, Uri uri) async {
    try {
      final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched && context.mounted) {
        _showError(context, 'Could not open $uri');
      }
    } catch (e) {
      if (context.mounted) _showError(context, 'Error: $e');
    }
  }

  void _showError(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
    );
  }

  // ── JSON utilities ────────────────────────────────────────────

  void _formatJson(BuildContext context) {
    try {
      final parsed = jsonDecode(content);
      final formatted = const JsonEncoder.withIndent('  ').convert(parsed);
      Clipboard.setData(ClipboardData(text: formatted));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Formatted JSON copied to clipboard'), duration: Duration(seconds: 1)),
      );
    } catch (_) {
      _showError(context, 'Invalid JSON — cannot format');
    }
  }

  void _validateJson(BuildContext context) {
    try {
      jsonDecode(content);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('✓ Valid JSON'), duration: Duration(seconds: 2), backgroundColor: Colors.green),
      );
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('✗ Invalid JSON: ${e.toString().split('\\n').first}'), duration: const Duration(seconds: 4), backgroundColor: Colors.red),
      );
    }
  }

  void _minifyJson(BuildContext context) {
    try {
      final parsed = jsonDecode(content);
      final minified = jsonEncode(parsed);
      Clipboard.setData(ClipboardData(text: minified));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Minified JSON copied to clipboard'), duration: Duration(seconds: 1)),
      );
    } catch (_) {
      _showError(context, 'Invalid JSON — cannot minify');
    }
  }

  // ── Code utilities ────────────────────────────────────────────

  void _copyRawCode(BuildContext context) {
    String raw = content.trim();
    // Strip markdown code fences
    if (raw.startsWith('```')) {
      final lines = raw.split('\\n');
      // Remove first line (e.g. ```dart)
      raw = lines.skip(1).join('\\n');
      // Remove last line if it's ```
      if (raw.trimRight().endsWith('```')) {
        raw = raw.trimRight().substring(0, raw.trimRight().lastIndexOf('```'));
      }
    }
    Clipboard.setData(ClipboardData(text: raw.trim()));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Raw code copied (no fences)'), duration: Duration(seconds: 1)),
    );
  }

  // ── Phone detection ───────────────────────────────────────────

  bool _isPhone(String text) {
    // Match international and local phone formats
    final phoneRe = RegExp(r'^\\+?[\\d\\s\\-\\(\\)\\.]{7,20}$');
    return phoneRe.hasMatch(text);
  }
}