import 'package:test/test.dart';
import 'package:clipboard_manager/services/jev_triage_service.dart';

void main() {
  group('RetroactiveTriage Logic Tests', () {
    final triage = JevTriageService.instance;

    test('Classifies legacy items without source_app', () {
      final codeVerdict = triage.classifyTier0('function hello() { return 1; }');
      expect(codeVerdict.category, equals('CODE'));

      final urlVerdict = triage.classifyTier0('https://flutter.dev');
      expect(urlVerdict.category, equals('URL'));

      final jsonVerdict = triage.classifyTier0('{"status": "ok"}');
      expect(jsonVerdict.category, equals('DATA'));
    });

    test('Constructs valid ai._triage payload', () {
      final verdict = triage.classifyTier0('sk-abc123def456ghi789jkl012mno345');
      final payload = {
        '_triage': {
          'category': verdict.category,
          'confidence': verdict.confidence,
          'tags': verdict.suggestedTags,
          'transient': verdict.isTransient,
          'source_app': '',
          'triaged_at': DateTime.now().toIso8601String(),
        }
      };

      expect(payload['_triage']!['category'], equals('CREDENTIAL'));
      expect(payload['_triage']!['tags'], contains('secret'));
    });
  });
}
