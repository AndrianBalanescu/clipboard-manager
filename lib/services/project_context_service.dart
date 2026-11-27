/// Project Context Detector: infers the active development project
/// from `source_app` and file paths embedded in clipboard text.
class ProjectContextService {
  static final ProjectContextService instance = ProjectContextService._();
  ProjectContextService._();

  static final RegExp _pathRegex = RegExp(
    r'(?:~/|/Users/[\w\-]+/|/home/[\w\-]+/|/var/|/tmp/|C:\\|[a-zA-Z]:\\)(?:Projects/|workspace/|code/|repos/)?([\w\-]+)/',
  );

  /// Infers project name from clipboard content and source app.
  /// Returns null if no strong project signal is detected.
  String? inferProject(String content, {String? sourceApp}) {
    if (content.isEmpty) return null;

    // 1. Path-based detection (strongest signal: e.g. ~/Projects/flomaster/src/...)
    final match = _pathRegex.firstMatch(content);
    if (match != null && match.groupCount >= 1) {
      final candidate = match.group(1);
      if (candidate != null &&
          candidate.isNotEmpty &&
          !_isGenericFolder(candidate)) {
        return candidate;
      }
    }

    // 2. Git repo / branch mentions (e.g. "git checkout feature/flomaster-auth")
    final gitMatch = RegExp(r'\b(?:git clone|git checkout|git switch)\s+[\w\-./:]*?([\w\-]+)(?:\.git|\s|$)')
        .firstMatch(content);
    if (gitMatch != null && gitMatch.groupCount >= 1) {
      final candidate = gitMatch.group(1);
      if (candidate != null && candidate.isNotEmpty && !_isGenericFolder(candidate)) {
        return candidate;
      }
    }

    return null;
  }

  bool _isGenericFolder(String name) {
    final lower = name.toLowerCase();
    return const {
      'src',
      'lib',
      'test',
      'bin',
      'build',
      'dist',
      'target',
      'node_modules',
      'vendor',
      'tmp',
      'var',
      'users',
      'home',
      'projects',
      'workspace',
      'code',
      'repos',
    }.contains(lower);
  }
}
