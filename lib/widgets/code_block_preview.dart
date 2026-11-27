import 'package:flutter/material.dart';
import 'package:flutter_highlight/themes/github.dart';
import 'package:flutter_highlight/themes/atom-one-dark.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:highlight/highlight.dart' show highlight, Node;
import '../utils/content_type_detector.dart';
import '../utils/theme.dart';

/// LRU cache of rendered [TextSpan] trees keyed by (code, language). The
/// highlight parser runs on every widget build otherwise; at grid scale a
/// single scroll pass could re-parse dozens of code cards per frame.
final Map<String, List<InlineSpan>> _highlightCache = <String, List<InlineSpan>>{};
const int _highlightCacheMax = 128;

List<InlineSpan>? _cachedSpans(String key) {
  final spans = _highlightCache.remove(key);
  if (spans != null) {
    // Re-insert to mark as recently used.
    _highlightCache[key] = spans;
  }
  return spans;
}

void _storeSpans(String key, List<InlineSpan> spans) {
  _highlightCache[key] = spans;
  while (_highlightCache.length > _highlightCacheMax) {
    _highlightCache.remove(_highlightCache.keys.first);
  }
}

/// Null-safe reimplementation of flutter_highlight's node converter. The
/// library version throws on nodes with children and a null className
/// (`node.className!`); here a null class simply falls back to the root style.
List<InlineSpan> _convertNodes(
  List<Node> nodes,
  Map<String, TextStyle> theme,
  TextStyle baseStyle,
) {
  final rootStyle = (theme['root'] ?? const TextStyle()).merge(baseStyle);
  final spans = <InlineSpan>[];

  void traverse(Node node, List<InlineSpan> target, TextStyle style) {
    if (node.value != null) {
      target.add(TextSpan(
        text: node.value,
        style: node.className == null
            ? style
            : (theme[node.className]?.merge(baseStyle) ?? style),
      ));
    } else if (node.children != null) {
      final childStyle = node.className == null
          ? style
          : (theme[node.className]?.merge(baseStyle) ?? style);
      final children = <InlineSpan>[];
      target.add(TextSpan(children: children, style: childStyle));
      for (final child in node.children!) {
        traverse(child, children, childStyle);
      }
    }
  }

  for (final node in nodes) {
    traverse(node, spans, rootStyle);
  }
  return spans;
}

/// Full-bleed code block preview with syntax highlighting and corner language icon
class CodeBlockPreview extends StatelessWidget {
  final String code;
  final String? language;
  final bool isDark;
  final bool isGridView;
  final int? maxLines;

  const CodeBlockPreview({
    super.key,
    required this.code,
    this.language,
    required this.isDark,
    this.isGridView = false,
    this.maxLines,
  });

  String get _detectedLanguage {
    if (language != null) return language!;
    return ContentTypeDetector.detectLanguage(code) ?? 'plaintext';
  }

  String get _cleanCode {
    // Remove markdown code fences if present
    String cleaned = code.trim();
    if (cleaned.startsWith('```')) {
      final lines = cleaned.split('\n');
      if (lines.length > 1) {
        cleaned = lines.skip(1).take(lines.length - 2).join('\n');
      } else {
        cleaned = cleaned.replaceAll(RegExp(r'```\w*\n?'), '');
      }
    }
    if (cleaned.startsWith('~~~')) {
      cleaned = cleaned.replaceAll(RegExp(r'~~~\w*\n?'), '');
      cleaned = cleaned.replaceAll(RegExp(r'\n?~~~'), '');
    }

    // Truncate very long code blocks for grid view
    if (isGridView && maxLines != null && cleaned.length > 500) {
      final lines = cleaned.split('\n');
      if (lines.length > maxLines!) {
        cleaned = '${lines.take(maxLines!).join('\n')}\n...';
      }
    }

    return cleaned;
  }

  @override
  Widget build(BuildContext context) {
    // Zinc-matching dark palette: atom-one token colors on the card's own
    // dark background so the block blends with the zinc card surface instead
    // of the harsh monokai green-black.
    final Map<String, TextStyle> theme;
    if (isDark) {
      theme = Map<String, TextStyle>.of(atomOneDarkTheme);
      theme['root'] = const TextStyle(
        color: AppTheme.textBright,
        backgroundColor: AppTheme.cardDark,
      );
      // Keep comments readable on the darker background.
      theme['comment'] = const TextStyle(
        color: AppTheme.textSecondary,
        fontStyle: FontStyle.italic,
      );
      theme['quote'] = const TextStyle(
        color: AppTheme.textSecondary,
        fontStyle: FontStyle.italic,
      );
    } else {
      theme = githubTheme;
    }
    final languageMap = _getLanguageMap();
    final lang = _detectedLanguage;
    final hlLang = languageMap[lang.toLowerCase()] ?? 'plaintext';

    // flutter_highlight 0.7.0's HighlightView._convert() force-unwraps
    // node.className! on nodes that carry children but no class name, throwing
    // "Null check operator used on a null value" DURING BUILD for certain code
    // payloads. Because that throw happens inside the child's build, a parent
    // try/catch cannot contain it — it takes down the whole grid build (red
    // ErrorWidget + seemingly "vanished" items on scroll). So parse here
    // ourselves with a null-safe converter, cache the resulting span tree, and
    // degrade to plain monospace text if the parser throws at all.
    final clean = _cleanCode;
    final cacheKey = '$hlLang\x00${isDark ? 'd' : 'l'}\x00$clean';
    const baseStyle = TextStyle(
      fontSize: 11,
      fontFamily: 'monospace',
      height: 1.38,
    );

    List<InlineSpan>? spans = _cachedSpans(cacheKey);
    if (spans == null) {
      try {
        final result = highlight.parse(clean, language: hlLang);
        spans = _convertNodes(result.nodes ?? const [], theme, baseStyle);
        _storeSpans(cacheKey, spans);
      } catch (_) {
        spans = [
          TextSpan(
            text: clean,
            style: baseStyle.merge(theme['root'] ?? const TextStyle()),
          ),
        ];
        _storeSpans(cacheKey, spans);
      }
    }

    final codeWidget = RichText(text: TextSpan(children: spans));

    return Container(
      color: isDark ? AppTheme.cardDark : const Color(0xFFF6F8FA),
      width: double.infinity,
      child: Stack(
        children: [
          // Code content full bleed. Nested scroll keeps the highlighted
          // RichText at its intrinsic width so narrow grid tiles can never
          // squeeze tokens into one-character-per-line wrapping, and ClipRect
          // guarantees nothing paints outside the card bounds.
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 28, 6),
            child: ClipRect(
              child: SingleChildScrollView(
                scrollDirection: Axis.vertical,
                physics: const ClampingScrollPhysics(),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: codeWidget,
                ),
              ),
            ),
          ),

          // Clean language logo/icon in top-right corner
          Positioned(
            top: 4,
            right: 4,
            child: _LanguageCornerIcon(
              language: lang,
              isDark: isDark,
            ),
          ),
        ],
      ),
    );
  }

  Map<String, String> _getLanguageMap() {
    return {
      'javascript': 'javascript',
      'js': 'javascript',
      'typescript': 'typescript',
      'ts': 'typescript',
      'python': 'python',
      'py': 'python',
      'java': 'java',
      'csharp': 'cs',
      'cs': 'cs',
      'cpp': 'cpp',
      'c': 'c',
      'rust': 'rust',
      'rs': 'rust',
      'go': 'go',
      'golang': 'go',
      'php': 'php',
      'sql': 'sql',
      'html': 'xml',
      'xml': 'xml',
      'css': 'css',
      'scss': 'scss',
      'dart': 'dart',
      'flutter': 'dart',
      'json': 'json',
      'yaml': 'yaml',
      'yml': 'yaml',
      'bash': 'bash',
      'sh': 'bash',
      'shell': 'bash',
      'zsh': 'bash',
      'markdown': 'markdown',
      'md': 'markdown',
      'dockerfile': 'dockerfile',
      'ruby': 'ruby',
      'rb': 'ruby',
      'swift': 'swift',
      'kotlin': 'kotlin',
      'kt': 'kotlin',
      'plaintext': 'plaintext',
    };
  }
}

class _LanguageCornerIcon extends StatelessWidget {
  final String language;
  final bool isDark;

  const _LanguageCornerIcon({
    required this.language,
    required this.isDark,
  });

  FaIconData _getLanguageIcon(String lang) {
    switch (lang.toLowerCase()) {
      case 'python':
      case 'py':
        return FontAwesomeIcons.python;
      case 'javascript':
      case 'js':
      case 'jsx':
      case 'node':
        return FontAwesomeIcons.js;
      case 'typescript':
      case 'ts':
      case 'tsx':
        return FontAwesomeIcons.typescript;
      case 'react':
        return FontAwesomeIcons.react;
      case 'vue':
      case 'vuejs':
        return FontAwesomeIcons.vuejs;
      case 'dart':
      case 'flutter':
        return FontAwesomeIcons.flutter;
      case 'rust':
      case 'rs':
        return FontAwesomeIcons.rust;
      case 'go':
      case 'golang':
        return FontAwesomeIcons.golang;
      case 'java':
        return FontAwesomeIcons.java;
      case 'c':
      case 'cpp':
      case 'c++':
        return FontAwesomeIcons.c;
      case 'csharp':
      case 'c#':
      case 'cs':
        return FontAwesomeIcons.microsoft;
      case 'php':
        return FontAwesomeIcons.php;
      case 'html':
      case 'html5':
        return FontAwesomeIcons.html5;
      case 'css':
      case 'css3':
      case 'scss':
      case 'sass':
      case 'less':
        return FontAwesomeIcons.css3Alt;
      case 'swift':
        return FontAwesomeIcons.swift;
      case 'ruby':
      case 'rb':
        return FontAwesomeIcons.gem;
      case 'sql':
      case 'mysql':
      case 'postgres':
      case 'sqlite':
        return FontAwesomeIcons.database;
      case 'bash':
      case 'sh':
      case 'zsh':
      case 'shell':
        return FontAwesomeIcons.terminal;
      case 'markdown':
      case 'md':
        return FontAwesomeIcons.markdown;
      case 'dockerfile':
      case 'docker':
        return FontAwesomeIcons.docker;
      case 'git':
        return FontAwesomeIcons.gitAlt;
      case 'android':
      case 'kotlin':
      case 'kt':
        return FontAwesomeIcons.android;
      case 'apple':
      case 'ios':
        return FontAwesomeIcons.apple;
      case 'linux':
        return FontAwesomeIcons.linux;
      default:
        return FontAwesomeIcons.code;
    }
  }

  Color _getLanguageColor(String lang, bool isDark) {
    switch (lang.toLowerCase()) {
      case 'python':
      case 'py':
        return const Color(0xFF387EB8);
      case 'javascript':
      case 'js':
      case 'jsx':
      case 'node':
        return const Color(0xFFE5C029);
      case 'typescript':
      case 'ts':
      case 'tsx':
        return const Color(0xFF3178C6);
      case 'react':
        return const Color(0xFF61DAFB);
      case 'vue':
      case 'vuejs':
        return const Color(0xFF42B883);
      case 'dart':
      case 'flutter':
        return const Color(0xFF02569B);
      case 'rust':
      case 'rs':
        return isDark ? const Color(0xFFDEA584) : const Color(0xFFB7410E);
      case 'go':
      case 'golang':
        return const Color(0xFF00ADD8);
      case 'java':
        return const Color(0xFFE76F00);
      case 'c':
      case 'cpp':
      case 'c++':
        return const Color(0xFF00599C);
      case 'csharp':
      case 'c#':
      case 'cs':
        return const Color(0xFF239120);
      case 'php':
        return const Color(0xFF777BB4);
      case 'html':
      case 'html5':
        return const Color(0xFFE34F26);
      case 'css':
      case 'css3':
      case 'scss':
      case 'sass':
      case 'less':
        return const Color(0xFF1572B6);
      case 'swift':
        return const Color(0xFFF05138);
      case 'ruby':
      case 'rb':
        return const Color(0xFFCC342D);
      case 'sql':
      case 'mysql':
      case 'postgres':
      case 'sqlite':
        return const Color(0xFF00758F);
      case 'bash':
      case 'sh':
      case 'zsh':
      case 'shell':
        return isDark ? const Color(0xFF4EAA25) : const Color(0xFF2E7D32);
      case 'dockerfile':
      case 'docker':
        return const Color(0xFF2496ED);
      case 'git':
        return const Color(0xFFF05032);
      case 'android':
      case 'kotlin':
      case 'kt':
        return const Color(0xFF7F52FF);
      default:
        return isDark ? const Color(0xFFA1A1AA) : const Color(0xFF71717A);
    }
  }

  @override
  Widget build(BuildContext context) {
    final icon = _getLanguageIcon(language);
    final color = _getLanguageColor(language, isDark);
    final tooltipText = language.toUpperCase();

    return Tooltip(
      message: tooltipText,
      preferBelow: false,
      waitDuration: const Duration(milliseconds: 250),
      child: Container(
        padding: const EdgeInsets.all(3.5),
        decoration: BoxDecoration(
          color: (isDark ? AppTheme.surfaceElevatedDark : AppTheme.cardLight)
              .withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: (isDark ? AppTheme.textBright : AppTheme.textPrimary)
                .withValues(alpha: 0.08),
            width: 0.5,
          ),
          boxShadow: [
            BoxShadow(
              color: AppTheme.baseDark.withValues(alpha: 0.15),
              blurRadius: 3,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: FaIcon(
          icon,
          size: 11,
          color: color,
        ),
      ),
    );
  }
}
