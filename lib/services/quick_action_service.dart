import 'dart:convert';

/// Quick Action Transformation result.
class QuickActionResult {
  final String transformedText;
  final String actionName;
  final String description;

  const QuickActionResult({
    required this.transformedText,
    required this.actionName,
    required this.description,
  });
}

/// Quick Action Stripper & Transform: instant in-process modifiers for clipboard text.
///
/// Features:
/// 1. Tracking Stripper: cleans UTM, fbclid, gclid, and analytics queries from URLs.
/// 2. JSON Formatter: Prettify (2-space indented) or Minify (single-line compact).
/// 3. String Escaper: escapes newlines/quotes for embedding inside source code strings.
class QuickActionService {
  static final QuickActionService instance = QuickActionService._();
  QuickActionService._();

  static final List<String> _trackingQueryParams = [
    'utm_source',
    'utm_medium',
    'utm_campaign',
    'utm_term',
    'utm_content',
    'fbclid',
    'gclid',
    'msclkid',
    'mc_cid',
    'mc_eid',
    'ref',
    'source',
    '_ga',
    'yclid',
  ];

  /// Cleans tracking query parameters from URLs.
  QuickActionResult stripUrlTracking(String rawUrl) {
    try {
      final uri = Uri.parse(rawUrl.trim());
      if (!uri.hasScheme || !uri.hasAuthority) {
        return QuickActionResult(
          transformedText: rawUrl,
          actionName: 'Strip Tracking',
          description: 'Not a valid URL',
        );
      }

      final cleanQueryParameters = Map<String, String>.from(uri.queryParameters)
        ..removeWhere((key, _) =>
            _trackingQueryParams.contains(key.toLowerCase()) ||
            key.toLowerCase().startsWith('utm_'));

      final cleanUri = uri.replace(
        queryParameters: cleanQueryParameters.isEmpty ? null : cleanQueryParameters,
      );

      final result = cleanUri.toString();
      final strippedCount = uri.queryParameters.length - cleanQueryParameters.length;

      return QuickActionResult(
        transformedText: result,
        actionName: 'Strip Tracking',
        description: strippedCount > 0
            ? 'Removed $strippedCount tracking parameter(s)'
            : 'No tracking parameters found',
      );
    } catch (_) {
      return QuickActionResult(
        transformedText: rawUrl,
        actionName: 'Strip Tracking',
        description: 'Failed to parse URL',
      );
    }
  }

  /// Prettifies JSON with 2-space indentation.
  QuickActionResult prettifyJson(String raw) {
    try {
      final parsed = jsonDecode(raw.trim());
      const encoder = JsonEncoder.withIndent('  ');
      return QuickActionResult(
        transformedText: encoder.convert(parsed),
        actionName: 'Prettify JSON',
        description: 'Formatted with 2-space indentation',
      );
    } catch (e) {
      return QuickActionResult(
        transformedText: raw,
        actionName: 'Prettify JSON',
        description: 'Invalid JSON format',
      );
    }
  }

  /// Minifies JSON to a single compact line.
  QuickActionResult minifyJson(String raw) {
    try {
      final parsed = jsonDecode(raw.trim());
      return QuickActionResult(
        transformedText: jsonEncode(parsed),
        actionName: 'Minify JSON',
        description: 'Collapsed to single line',
      );
    } catch (e) {
      return QuickActionResult(
        transformedText: raw,
        actionName: 'Minify JSON',
        description: 'Invalid JSON format',
      );
    }
  }

  /// Escapes quotes, backslashes, and newlines for string literal insertion.
  QuickActionResult escapeForStringLiteral(String raw) {
    final escaped = raw
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll('\n', r'\n')
        .replaceAll('\r', r'\r')
        .replaceAll('\t', r'\t');

    return QuickActionResult(
      transformedText: '"$escaped"',
      actionName: 'Escape String Literal',
      description: 'Escaped for code insertion',
    );
  }
}
