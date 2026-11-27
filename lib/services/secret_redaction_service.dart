/// Secret & credential detection and redaction service.
/// Prevents accidental leaks of API tokens, private keys, and passwords.
class SecretRedactionService {
  static final SecretRedactionService instance = SecretRedactionService._();
  SecretRedactionService._();

  static final List<RegExp> _secretPatterns = [
    // OpenAI API Keys
    RegExp(r'sk-[a-zA-Z0-9]{20,T3BlbkFJ[a-zA-Z0-9]{20,}', caseSensitive: false),
    RegExp(r'sk-proj-[a-zA-Z0-9_\-]{40,}', caseSensitive: false),

    // GitHub Personal Access Tokens
    RegExp(r'ghp_[a-zA-Z0-9]{36}'),
    RegExp(r'github_pat_[a-zA-Z0-9_]{60,}'),

    // AWS Access Key IDs
    RegExp(r'(?:A3T[A-Z0-9]|AKIA|AGPA|AIDA|AROA|AIPA|ANPA|ANVA|ASIA)[A-Z0-9]{16}'),

    // Slack Tokens
    RegExp(r'xox[baprs]-[0-9]{10,13}-[0-9]{10,13}[a-zA-Z0-9-]*'),

    // Private RSA / SSH / PGP Keys
    RegExp(r'-----BEGIN\s+(?:RSA\s+)?PRIVATE\s+KEY-----[\s\S]*?-----END\s+(?:RSA\s+)?PRIVATE\s+KEY-----'),

    // Generic Bearer & JWT Tokens
    RegExp(r'Bearer\s+ey[a-zA-Z0-9_\-]+\.ey[a-zA-Z0-9_\-]+\.[a-zA-Z0-9_\-]+'),
    RegExp(r'\beyJ[a-zA-Z0-9_\-]{20,}\.eyJ[a-zA-Z0-9_\-]{20,}\.[a-zA-Z0-9_\-]{20,}\b'),

    // Generic API Key assignments (e.g. api_key = "...", secret = "...")
    RegExp(r"""(?:api[_-]?key|secret[_-]?key|access[_-]?token)\s*[:=]\s*["']([a-zA-Z0-9_\-]{24,})["']""", caseSensitive: false),
  ];

  /// Checks whether the text contains any suspected sensitive credentials.
  bool containsSensitiveSecrets(String text) {
    if (text.isEmpty) return false;
    for (final pattern in _secretPatterns) {
      if (pattern.hasMatch(text)) return true;
    }
    return false;
  }

  /// Replaces all suspected credentials with a safe masked representation.
  String redactSecrets(String text) {
    if (text.isEmpty) return text;
    String redacted = text;

    for (final pattern in _secretPatterns) {
      redacted = redacted.replaceAllMapped(pattern, (match) {
        final val = match.group(0)!;
        if (val.startsWith('-----BEGIN')) {
          return '-----BEGIN PRIVATE KEY-----\n[REDACTED PRIVATE KEY]\n-----END PRIVATE KEY-----';
        }
        if (val.length <= 8) {
          return '***REDACTED***';
        }
        final prefix = val.substring(0, 4);
        final suffix = val.substring(val.length - 3);
        return '$prefix...[REDACTED]...$suffix';
      });
    }

    return redacted;
  }

  /// Counts the total number of credentials detected in the snippet.
  int countSecrets(String text) {
    if (text.isEmpty) return 0;
    int count = 0;
    for (final pattern in _secretPatterns) {
      count += pattern.allMatches(text).length;
    }
    return count;
  }
}
