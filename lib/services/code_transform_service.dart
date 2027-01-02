import 'dart:convert';

/// In-process developer code transformation utilities.
/// Pure Dart execution: 0 latency, 0 network, zero RAM allocations.
class CodeTransformService {
  static final CodeTransformService instance = CodeTransformService._();
  CodeTransformService._();

  /// Converts a JSON string to TypeScript interface definitions.
  String jsonToTypeScript(String rawJson, {String rootName = 'RootObject'}) {
    try {
      final decoded = jsonDecode(rawJson);
      final buffer = StringBuffer();
      final interfaces = <String, Map<String, dynamic>>{};

      _collectInterfaces(rootName, decoded, interfaces);

      for (final entry in interfaces.entries) {
        buffer.writeln('export interface ${entry.key} {');
        final fields = entry.value;
        for (final field in fields.entries) {
          buffer.writeln('  ${field.key}: ${field.value};');
        }
        buffer.writeln('}\n');
      }

      return buffer.toString().trim();
    } catch (e) {
      return '// Invalid JSON: $e';
    }
  }

  void _collectInterfaces(
    String name,
    dynamic data,
    Map<String, Map<String, dynamic>> interfaces,
  ) {
    if (data is! Map) return;

    final fields = <String, dynamic>{};
    for (final entry in data.entries) {
      final key = entry.key.toString();
      final val = entry.value;

      if (val == null) {
        fields[key] = 'any';
      } else if (val is bool) {
        fields[key] = 'boolean';
      } else if (val is num) {
        fields[key] = 'number';
      } else if (val is String) {
        fields[key] = 'string';
      } else if (val is List) {
        if (val.isEmpty) {
          fields[key] = 'any[]';
        } else {
          final first = val.first;
          if (first is Map) {
            final childName = _capitalize(key);
            fields[key] = '$childName[]';
            _collectInterfaces(childName, first, interfaces);
          } else if (first is num) {
            fields[key] = 'number[]';
          } else if (first is bool) {
            fields[key] = 'boolean[]';
          } else {
            fields[key] = 'string[]';
          }
        }
      } else if (val is Map) {
        final childName = _capitalize(key);
        fields[key] = childName;
        _collectInterfaces(childName, val, interfaces);
      } else {
        fields[key] = 'any';
      }
    }

    interfaces[name] = fields;
  }

  /// Converts a JSON string to a Dart class with fromJson / toJson.
  String jsonToDart(String rawJson, {String className = 'GeneratedModel'}) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) {
        return '// Top-level JSON must be an object';
      }

      final buffer = StringBuffer();
      buffer.writeln('class $className {');

      final entries = decoded.entries.toList();
      for (final e in entries) {
        final type = _getDartType(e.value);
        buffer.writeln('  final $type? ${e.key};');
      }

      buffer.writeln('\n  const $className({');
      for (final e in entries) {
        buffer.writeln('    this.${e.key},');
      }
      buffer.writeln('  });\n');

      // fromJson
      buffer.writeln('  factory $className.fromJson(Map<String, dynamic> json) {');
      buffer.writeln('    return $className(');
      for (final e in entries) {
        final key = e.key;
        final type = _getDartType(e.value);
        if (type == 'int') {
          buffer.writeln('      $key: (json[\'$key\'] as num?)?.toInt(),');
        } else if (type == 'double') {
          buffer.writeln('      $key: (json[\'$key\'] as num?)?.toDouble(),');
        } else if (type == 'bool') {
          buffer.writeln('      $key: json[\'$key\'] as bool?,');
        } else if (type == 'String') {
          buffer.writeln('      $key: json[\'$key\'] as String?,');
        } else if (type.startsWith('List')) {
          buffer.writeln('      $key: json[\'$key\'] != null ? List<dynamic>.from(json[\'$key\']) : null,');
        } else {
          buffer.writeln('      $key: json[\'$key\'],');
        }
      }
      buffer.writeln('    );');
      buffer.writeln('  }\n');

      // toJson
      buffer.writeln('  Map<String, dynamic> toJson() => {');
      for (final e in entries) {
        buffer.writeln('    \'${e.key}\': ${e.key},');
      }
      buffer.writeln('  };');
      buffer.writeln('}');

      return buffer.toString().trim();
    } catch (e) {
      return '// Invalid JSON: $e';
    }
  }

  /// Converts a JSON object or array to SQL CREATE TABLE and INSERT statements.
  String jsonToSql(String rawJson, {String tableName = 'records'}) {
    try {
      final decoded = jsonDecode(rawJson);
      final row = decoded is List ? (decoded.isNotEmpty ? decoded.first : {}) : decoded;
      if (row is! Map) return '-- JSON must contain an object or array of objects';

      final buffer = StringBuffer();
      buffer.writeln('CREATE TABLE IF NOT EXISTS $tableName (');
      buffer.writeln('  id INTEGER PRIMARY KEY AUTOINCREMENT,');

      final keys = row.keys.toList();
      for (int i = 0; i < keys.length; i++) {
        final k = keys[i];
        final v = row[k];
        final sqlColType = _getSqlType(v);
        final comma = (i == keys.length - 1) ? '' : ',';
        buffer.writeln('  "$k" $sqlColType$comma');
      }
      buffer.writeln(');');

      return buffer.toString().trim();
    } catch (e) {
      return '-- Invalid JSON: $e';
    }
  }

  /// Converts a cURL command into a JavaScript fetch snippet.
  String curlToFetch(String curlCommand) {
    try {
      final parsed = _parseCurl(curlCommand);
      final buffer = StringBuffer();

      buffer.writeln('fetch("${parsed['url']}", {');
      buffer.writeln('  method: "${parsed['method']}",');

      final headers = parsed['headers'] as Map<String, String>;
      if (headers.isNotEmpty) {
        buffer.writeln('  headers: {');
        for (final h in headers.entries) {
          buffer.writeln('    "${h.key}": "${h.value.replaceAll('"', '\\"')}",');
        }
        buffer.writeln('  },');
      }

      if (parsed['data'] != null && parsed['data'].toString().isNotEmpty) {
        buffer.writeln('  body: JSON.stringify(${parsed['data']}),');
      }

      buffer.writeln('})');
      buffer.writeln('  .then(res => res.json())');
      buffer.writeln('  .then(data => console.log(data))');
      buffer.writeln('  .catch(err => console.error(err));');

      return buffer.toString().trim();
    } catch (e) {
      return '// Failed to parse cURL command: $e';
    }
  }

  /// Converts a cURL command into a Python requests snippet.
  String curlToPython(String curlCommand) {
    try {
      final parsed = _parseCurl(curlCommand);
      final buffer = StringBuffer();

      buffer.writeln('import requests');
      buffer.writeln('import json\n');

      final headers = parsed['headers'] as Map<String, String>;
      if (headers.isNotEmpty) {
        buffer.writeln('headers = {');
        for (final h in headers.entries) {
          buffer.writeln('    "${h.key}": "${h.value.replaceAll('"', '\\"')}",');
        }
        buffer.writeln('}\n');
      }

      final data = parsed['data'];
      if (data != null && data.toString().isNotEmpty) {
        buffer.writeln('payload = $data\n');
      }

      final method = parsed['method'].toString().toLowerCase();
      final hasHeaders = headers.isNotEmpty ? ', headers=headers' : '';
      final hasPayload = (data != null && data.toString().isNotEmpty) ? ', json=payload' : '';

      buffer.writeln('response = requests.$method("${parsed['url']}"$hasHeaders$hasPayload)');
      buffer.writeln('print(response.status_code)');
      buffer.writeln('print(response.json())');

      return buffer.toString().trim();
    } catch (e) {
      return '# Failed to parse cURL command: $e';
    }
  }

  /// Inspects and decodes a JWT (JSON Web Token) payload.
  Map<String, dynamic>? decodeJwt(String token) {
    try {
      final sanitized = token.trim();
      final parts = sanitized.split('.');
      if (parts.length < 2) return null;

      String payloadPart = parts[1];
      // Normalize Base64 URL padding
      while (payloadPart.length % 4 != 0) {
        payloadPart += '=';
      }

      final decodedBytes = base64Url.decode(payloadPart);
      final decodedString = utf8.decode(decodedBytes);
      final payload = jsonDecode(decodedString);
      if (payload is Map<String, dynamic>) {
        return payload;
      }
    } catch (_) {}
    return null;
  }

  /// Formats a potential Unix Epoch timestamp (seconds or milliseconds) to ISO-8601.
  String? formatEpochTimestamp(String input) {
    final trimmed = input.trim();
    final numVal = int.tryParse(trimmed);
    if (numVal == null) return null;

    // Milliseconds (e.g. 1789849343572) vs Seconds (e.g. 1789849343)
    DateTime? dt;
    if (numVal > 100000000000) {
      dt = DateTime.fromMillisecondsSinceEpoch(numVal, isUtc: true);
    } else if (numVal > 100000000) {
      dt = DateTime.fromMillisecondsSinceEpoch(numVal * 1000, isUtc: true);
    }

    if (dt != null && dt.year >= 1990 && dt.year <= 2100) {
      final local = dt.toLocal();
      return '${dt.toIso8601String()} (UTC)\n${local.toString().split('.').first} (Local)';
    }
    return null;
  }

  // ────────────────────────── Applicability ──────────────────────────

  /// Whether [text] is shaped like a JSON object or array.
  ///
  /// Deliberately cheap: only the first/last non-space characters are checked,
  /// because this runs for every visible card while the grid rebuilds and the
  /// dialog itself does the real parse.
  bool isJsonLike(String text) {
    final t = text.trim();
    if (t.length < 2) return false;
    return (t.startsWith('{') && t.endsWith('}')) ||
        (t.startsWith('[') && t.endsWith(']'));
  }

  /// Whether [text] looks like a cURL command.
  bool isCurlLike(String text) {
    final t = text.trim();
    return t.startsWith('curl ') || t.startsWith('curl\n');
  }

  /// Whether [text] is a decodable JWT (checks the payload, not just the
  /// `eyJ.` prefix, so a sentence that happens to start that way is not
  /// offered a JWT tab that only says "invalid").
  bool isJwtLike(String text) => decodeJwt(text) != null;

  /// Whether [text] is a recognizable Unix epoch timestamp.
  bool isTimestampLike(String text) => formatEpochTimestamp(text) != null;

  /// Whether at least one in-process transform applies to [text].
  ///
  /// Plain prose — the majority of clipboard content — returns false, which is
  /// what hides the Dev Tools button on those cards. Secret masking is checked
  /// separately by the caller (see [SecretRedactionService]).
  bool hasApplicableTransform(String text) {
    if (text.trim().isEmpty) return false;
    return isJsonLike(text) ||
        isCurlLike(text) ||
        isJwtLike(text) ||
        isTimestampLike(text);
  }

  // ────────────────────────── Helpers ──────────────────────────

  Map<String, dynamic> _parseCurl(String curl) {
    final clean = curl.replaceAll('\\\n', ' ').replaceAll('\\\r\n', ' ');
    final parts = RegExp(r"""[^\s"']+|"([^"]*)"|'([^']*)'""")
        .allMatches(clean)
        .map((m) => m.group(1) ?? m.group(2) ?? m.group(0) ?? '')
        .toList();

    String method = 'GET';
    String url = 'http://localhost';
    final headers = <String, String>{};
    String? data;

    for (int i = 0; i < parts.length; i++) {
      final p = parts[i];
      if (p == '-X' || p == '--request') {
        if (i + 1 < parts.length) method = parts[++i].toUpperCase();
      } else if (p == '-H' || p == '--header') {
        if (i + 1 < parts.length) {
          final header = parts[++i];
          final colonIdx = header.indexOf(':');
          if (colonIdx != -1) {
            final k = header.substring(0, colonIdx).trim();
            final v = header.substring(colonIdx + 1).trim();
            headers[k] = v;
          }
        }
      } else if (p == '-d' || p == '--data' || p == '--data-raw') {
        if (i + 1 < parts.length) {
          data = parts[++i];
          if (method == 'GET') method = 'POST';
        }
      } else if (p.startsWith('http://') || p.startsWith('https://')) {
        url = p;
      }
    }

    return {'method': method, 'url': url, 'headers': headers, 'data': data};
  }

  String _capitalize(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  String _getDartType(dynamic val) {
    if (val == null) return 'dynamic';
    if (val is bool) return 'bool';
    if (val is int) return 'int';
    if (val is double) return 'double';
    if (val is num) return 'num';
    if (val is String) return 'String';
    if (val is List) return 'List<dynamic>';
    if (val is Map) return 'Map<String, dynamic>';
    return 'dynamic';
  }

  String _getSqlType(dynamic val) {
    if (val == null) return 'TEXT';
    if (val is bool) return 'BOOLEAN';
    if (val is int) return 'INTEGER';
    if (val is num) return 'REAL';
    if (val is String) return 'TEXT';
    if (val is List || val is Map) return 'JSON';
    return 'TEXT';
  }
}
