import 'dart:convert';

/// Minimal-but-real cURL command parser for OpenAI-compatible endpoints.
///
/// Handles the shapes people actually paste from docs and `curl` snippets:
///
/// ```sh
/// curl --fail-with-body --silent --show-error \
///   'http://homelab:20590/v1/chat/completions' \
///   -H 'Authorization: Bearer gf-20590' \
///   -H 'Content-Type: application/json' \
///   --data-raw '{"model":"hypermini/minicpm5-2b","messages":[...]}'
/// ```
///
/// Line continuations, single/double quoting and backslash escapes are all
/// understood; unknown flags are ignored but their value tokens are never
/// mistaken for the URL (the URL must look like http(s)).
class CurlImport {
  const CurlImport({
    required this.url,
    required this.method,
    required this.headers,
    required this.bearerToken,
    this.data,
    this.model,
  });

  final String url;
  final String method;
  final Map<String, String> headers;
  final String bearerToken;
  final String? data;
  final String? model;

  /// Endpoint root derived from [url]: `/v1/chat/completions` → `/v1`.
  String get baseUrl => CurlParser.baseUrlFromUrl(url);

  bool get isValid => baseUrl.isNotEmpty;

  /// Content-Type header, if the command declared one.
  String? get contentType {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == 'content-type') return entry.value;
    }
    return null;
  }
}

class CurlParser {
  CurlParser._();

  /// Returns null when [input] contains no recognisable URL.
  static CurlImport? parse(String input) {
    if (input.trim().isEmpty) return null;
    final tokens = tokenize(input);
    if (tokens.isEmpty) return null;

    var url = '';
    var method = '';
    final headers = <String, String>{};
    String? data;

    var i = 0;
    String? next() => i + 1 < tokens.length ? tokens[++i] : null;

    // Drop an optional leading `curl` invocation.
    if (tokens.first == 'curl' || tokens.first == 'curl.exe') i = 1;

    for (; i < tokens.length; i++) {
      final token = tokens[i];

      switch (token) {
        case '-X':
        case '--request':
          method = (next() ?? '').toUpperCase();
          break;
        case '-H':
        case '--header':
          final raw = next();
          if (raw != null) _addHeader(headers, raw);
          break;
        case '-d':
        case '--data':
        case '--data-raw':
        case '--data-binary':
        case '--data-ascii':
        case '--json':
          data ??= next() ?? '';
          break;
        case '--url':
          url = next() ?? '';
          break;
        case '-u':
        case '--user':
          final user = next();
          if (user != null) {
            headers['Authorization'] = 'Basic ${base64Encode(utf8.encode(user))}';
          }
          break;
        case '--compressed':
        case '--fail':
        case '--fail-with-body':
        case '--silent':
        case '--show-error':
        case '-s':
        case '-S':
        case '-f':
        case '-L':
        case '--location':
        case '-k':
        case '--insecure':
        case '-i':
        case '--include':
        case '-v':
        case '--verbose':
          break;
        default:
          if (token.startsWith('-') && token.length > 1) {
            // Flag with an inline value (-m30, --max-time=10) or an unknown
            // flag whose value is the following token. Skip the value unless
            // it is obviously a URL (which only `--url` would carry, handled
            // above).
            if (!token.contains('=')) {
              final peek = i + 1 < tokens.length ? tokens[i + 1] : '';
              if (peek.isNotEmpty &&
                  !peek.startsWith('-') &&
                  !looksLikeUrl(peek)) {
                i++;
              }
            }
            break;
          }
          if (url.isEmpty && looksLikeUrl(token)) {
            url = token;
          }
      }
    }

    if (url.isEmpty) {
      url = tokens.firstWhere(looksLikeUrl, orElse: () => '');
    }
    if (url.isEmpty) return null;

    String? model;
    if (data != null && data.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(data.trim());
        if (decoded is Map && decoded['model'] is String) {
          model = decoded['model'] as String;
        }
      } catch (_) {
        // Not JSON (form data etc.) — keep the raw body, no model.
      }
    }

    return CurlImport(
      url: url.trim(),
      method: method.isNotEmpty ? method : (data != null ? 'POST' : 'GET'),
      headers: Map<String, String>.unmodifiable(headers),
      bearerToken: _bearerFrom(headers),
      data: data,
      model: model,
    );
  }

  /// Converts a full endpoint URL into the Base URL used by the settings:
  /// `/v1/chat/completions` → `/v1`, `/v1/models` → `/v1`, bare origin kept.
  static String baseUrlFromUrl(String url) {
    var value = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (value.isEmpty) return '';

    // Strip only the leaf segment: `/v1/chat/completions` → `/v1`, never
    // `/v1` itself (that is the base the app needs).
    const suffixes = [
      '/chat/completions',
      '/completions',
      '/models',
      '/api/generate',
      '/api/tags',
    ];
    for (final suffix in suffixes) {
      if (value.endsWith(suffix)) {
        value = value.substring(0, value.length - suffix.length);
        break;
      }
    }
    return value.replaceAll(RegExp(r'/+$'), '');
  }

  /// Recognises the URL token among the command's arguments.
  static bool looksLikeUrl(String token) {
    if (token.startsWith('http://') || token.startsWith('https://')) {
      return true;
    }
    if (token.startsWith('www.')) return true;
    // host[:port][/path] — with a dotted name (api.openai.com) or an explicit
    // port (homelab:20590).
    if (!token.startsWith('-') &&
        RegExp(r'^[\w-]+(\.[\w-]+)+(:\d+)?(/|$)').hasMatch(token)) {
      return true;
    }
    return !token.startsWith('-') &&
        RegExp(r'^[\w-]+:\d+(/|$)').hasMatch(token);
  }

  static void _addHeader(Map<String, String> headers, String raw) {
    final index = raw.indexOf(':');
    if (index <= 0) return;
    final name = raw.substring(0, index).trim();
    final value = raw.substring(index + 1).trim();
    if (name.isEmpty) return;
    headers[name] = value;
  }

  static String _bearerFrom(Map<String, String> headers) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == 'authorization') {
        final value = entry.value.trim();
        final match =
            RegExp(r'^(?:Bearer|bearer|token)\s+(.+)$').firstMatch(value);
        if (match != null) return match.group(1)!.trim();
        return value;
      }
    }
    return '';
  }

  /// Splits a shell command into words, honouring quotes and continuations.
  static List<String> tokenize(String input) {
    final flattened = input.replaceAll(RegExp(r'\\\r?\n'), ' ');
    final tokens = <String>[];
    final buffer = StringBuffer();
    var bufferActive = false;
    var quote = 0; // 0 = none, 1 = single, 2 = double

    void flush() {
      if (bufferActive) {
        tokens.add(buffer.toString());
        buffer.clear();
        bufferActive = false;
      }
    }

    for (var i = 0; i < flattened.length; i++) {
      final ch = flattened[i];

      if (quote == 1) {
        if (ch == "'") {
          quote = 0;
        } else {
          buffer.write(ch);
        }
        continue;
      }

      if (quote == 2) {
        if (ch == '"') {
          quote = 0;
        } else if (ch == '\\' && i + 1 < flattened.length) {
          final next = flattened[i + 1];
          if (next == '"' || next == '\\' || next == r'$' || next == '`') {
            buffer.write(next);
            i++;
          } else if (next == 'n') {
            buffer.write('\n');
            i++;
          } else if (next == 't') {
            buffer.write('\t');
            i++;
          } else {
            buffer.write(ch);
          }
        } else {
          buffer.write(ch);
        }
        continue;
      }

      if (ch == "'") {
        quote = 1;
        bufferActive = true;
      } else if (ch == '"') {
        quote = 2;
        bufferActive = true;
      } else if (ch == '\\' && i + 1 < flattened.length) {
        buffer.write(flattened[i + 1]);
        bufferActive = true;
        i++;
      } else if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r') {
        flush();
      } else {
        buffer.write(ch);
        bufferActive = true;
      }
    }
    flush();
    return tokens;
  }
}
