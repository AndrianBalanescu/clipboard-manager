import 'package:test/test.dart';
import 'package:clipboard_manager/services/project_context_service.dart';

void main() {
  group('Acceptance: ProjectContextService inference', () {
    final svc = ProjectContextService.instance;

    test('infers project from ~/Projects/ file path', () {
      expect(svc.inferProject('copied from ~/Projects/flomaster/crates/core/src/main.rs'), 'flomaster');
    });

    test('infers project from /Users/ path', () {
      expect(svc.inferProject('error at /Users/dev/Projects/clipboardApp/lib/main.dart:42'), 'clipboardApp');
    });

    test('infers project from /home/ path', () {
      expect(svc.inferProject('see /home/dev/Projects/myapp/src/index.ts'), 'myapp');
    });

    test('returns null for plain prose', () {
      expect(svc.inferProject('hello world, just some text'), isNull);
    });

    test('returns null for generic folders', () {
      expect(svc.inferProject('from ~/Projects/src/main.rs'), isNull);
      expect(svc.inferProject('file in ~/lib/foo.dart'), isNull);
    });

    test('infers from git checkout command', () {
      final r = svc.inferProject('git checkout feature/flomaster-auth');
      expect(r, isNotNull);
    });
  });
}
