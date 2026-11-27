import 'package:test/test.dart';
import 'package:clipboard_manager/services/project_context_service.dart';

void main() {
  group('ProjectContextService Tests', () {
    final service = ProjectContextService.instance;

    test('Infers project name from POSIX file path', () {
      const text = '/Users/dev/Projects/clipboardApp/lib/main.dart';
      final project = service.inferProject(text);
      expect(project, equals('clipboardApp'));
    });

    test('Infers project name from git commands', () {
      const text = 'git clone https://github.com/flomaxer/flomaster.git';
      final project = service.inferProject(text);
      expect(project, equals('flomaster'));
    });

    test('Ignores generic folder names', () {
      const text = '/var/tmp/build/output.log';
      final project = service.inferProject(text);
      expect(project, isNull);
    });

    test('Returns null for text without project paths', () {
      const text = 'Hello world, remember to buy milk and eggs.';
      final project = service.inferProject(text);
      expect(project, isNull);
    });
  });
}
