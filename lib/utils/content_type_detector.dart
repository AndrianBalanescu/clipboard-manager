/// Utility to detect content type from clipboard text
class ContentTypeDetector {
  /// Detect the type of content
  static ContentType detect(String content) {
    if (content.trim().isEmpty) return ContentType.plain;

    // Check for URL
    if (_isUrl(content.trim())) {
      return ContentType.url;
    }

    // Check for code block (starts with common code patterns)
    if (_isCodeBlock(content)) {
      return ContentType.code;
    }

    // Check for JSON
    if (_isJson(content)) {
      return ContentType.json;
    }

    // Check for email
    if (_isEmail(content.trim())) {
      return ContentType.email;
    }

    // Check for file paths (one or more newline/space-separated local paths)
    if (_isFilePaths(content)) {
      return ContentType.filePath;
    }

    return ContentType.plain;
  }

  /// Detect programming language from code content
  static String? detectLanguage(String content) {
    // Remove markdown code fences if present
    String code = content.trim();
    if (code.startsWith('```')) {
      final lines = code.split('\n');
      if (lines.isNotEmpty) {
        final firstLine = lines.first;
        final langMatch = RegExp(r'^```(\w+)').firstMatch(firstLine);
        if (langMatch != null) {
          return langMatch.group(1);
        }
        code = lines.skip(1).join('\n');
      }
    }

    // Detect by keywords and patterns
    if (_hasPattern(code, [
      r'function\s+\w+\s*\(', // JavaScript function
      r'const\s+\w+\s*=', // ES6 const
      r'let\s+\w+\s*=', // ES6 let
      r'var\s+\w+\s*=', // JavaScript var
      r'=>\s*{', // Arrow function
      r'console\.log', // Console.log
    ])) {
      return 'javascript';
    }

    if (_hasPattern(code, [
      r'def\s+\w+\s*\(', // Python function
      r'import\s+\w+', // Python import
      r'from\s+\w+\s+import', // Python from import
      r'print\s*\(', // Python print
      r'if\s+__name__', // Python main
    ])) {
      return 'python';
    }

    // Dart must be checked BEFORE Java/C# — Dart's `class Foo extends Bar`,
    // `Widget build`, and `MaterialApp` are more specific than the generic
    // `class \w+` pattern. Otherwise all Dart code with `class` keyword is
    // misdetected as Java.
    // Note: `void main` alone is NOT sufficient — Java/C also use it.
    // We require at least one Flutter-specific signal OR `class ... extends`.
    if (_hasPattern(code, [
      r'class\s+\w+\s+extends\s+', // Dart class (extends is Dart convention)
      r'Widget\s+build', // Flutter build
      r'MaterialApp', // Flutter MaterialApp
    ])) {
      return 'dart';
    }

    if (_hasPattern(code, [
      r'class\s+\w+', // Java/C# class
      r'public\s+static\s+void\s+main', // Java main
      r'System\.out\.print', // Java print
      r'@override', // Java/C# override
      r'using\s+System', // C# using
    ])) {
      if (code.contains('using System') || code.contains('namespace')) {
        return 'csharp';
      }
      return 'java';
    }

    if (_hasPattern(code, [
      r'#include\s*<', // C/C++ include
      r'int\s+main\s*\(', // C main
      r'std::', // C++ std
      r'cout\s*<<', // C++ cout
    ])) {
      return 'cpp';
    }

    if (_hasPattern(code, [
      r'fn\s+\w+\s*\(', // Rust function
      r'let\s+mut\s+\w+', // Rust mutable
      r'println!\s*\(', // Rust println
      r'use\s+\w+::', // Rust use
    ])) {
      return 'rust';
    }

    if (_hasPattern(code, [
      r'func\s+\w+\s*\(', // Go function
      r'package\s+\w+', // Go package
      r'import\s*\(', // Go import
      r'fmt\.Print', // Go fmt
    ])) {
      return 'go';
    }

    if (_hasPattern(code, [
      r'<\?php', // PHP opening tag
      r'\$\w+\s*=', // PHP variable
      r'echo\s+', // PHP echo
    ])) {
      return 'php';
    }

    if (_hasPattern(code, [
      r'SELECT\s+.*\s+FROM', // SQL SELECT
      r'INSERT\s+INTO', // SQL INSERT
      r'CREATE\s+TABLE', // SQL CREATE
      r'WHERE\s+', // SQL WHERE
    ])) {
      return 'sql';
    }

    if (_hasPattern(code, [
      r'<html', // HTML
      r'<!DOCTYPE', // HTML doctype
      r'<div\s+', // HTML div
      r'<script', // HTML script
    ])) {
      return 'html';
    }

    if (_hasPattern(code, [
      r'\.css\s*{', // CSS
      r'@media', // CSS media query
      r'color:\s*', // CSS color
    ])) {
      return 'css';
    }

    // Default to plain text if no pattern matches
    return null;
  }

  static bool _isUrl(String text) {
    final urlPattern = RegExp(
      r'^https?://[^\s/$.?#].[^\s]*$',
      caseSensitive: false,
    );
    return urlPattern.hasMatch(text);
  }

  static bool _isEmail(String text) {
    final emailPattern = RegExp(
      r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$',
    );
    return emailPattern.hasMatch(text);
  }

  static bool _isCodeBlock(String content) {
    // Check for markdown code fences
    if (content.trim().startsWith('```') || content.trim().startsWith('~~~')) {
      return true;
    }

    // Check for common code patterns
    final codeIndicators = [
      r'function\s+',
      r'def\s+\w+\s*\(',
      r'class\s+\w+',
      r'#include',
      r'import\s+',
      r'package\s+',
      r'<\?php',
      r'SELECT\s+',
      r'<html',
      r'\.css\s*{',
    ];

    final lines = content.split('\n').where((l) => l.trim().isNotEmpty);
    if (lines.isEmpty) return false;

    int codeLineCount = 0;
    for (final line in lines.take(10)) {
      // Check if line matches code patterns
      for (final pattern in codeIndicators) {
        if (RegExp(pattern, caseSensitive: false).hasMatch(line)) {
          codeLineCount++;
          break;
        }
      }
    }

    // If more than 30% of lines look like code, consider it code
    return codeLineCount >= (lines.length * 0.3).ceil();
  }

  static bool _isFilePaths(String content) {
    final pathPattern = RegExp(
      r'^(?:file://|~|/|[A-Za-z]:\\\\)',
      caseSensitive: false,
    );
    final lines = content
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.isEmpty) return false;
    // Every non-empty line must look like a filesystem path.
    // Reject anything that looks like a sentence (contains spaces mid-path
    // without quoting is still allowed — Finder uses quoted paths rarely; we
    // keep the heuristic simple: must START with a path prefix).
    return lines.every((l) =>
        l.startsWith('file://') ||
        (pathPattern.hasMatch(l) && !l.contains('://')));
  }

  static bool _isJson(String content) {
    try {
      final trimmed = content.trim();
      if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
        // Try to parse as JSON
        // Simple check - if it starts and ends with braces and has key-value pairs
        if (RegExp(r'"[^"]+"\s*:').hasMatch(trimmed)) {
          return true;
        }
      }
      if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
        return true;
      }
    } catch (e) {
      return false;
    }
    return false;
  }

  static bool _hasPattern(String content, List<String> patterns) {
    for (final pattern in patterns) {
      if (RegExp(pattern, caseSensitive: false).hasMatch(content)) {
        return true;
      }
    }
    return false;
  }
}

enum ContentType {
  plain,
  url,
  code,
  json,
  email,
  filePath,
}
