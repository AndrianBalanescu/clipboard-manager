import 'package:test/test.dart';
import 'package:clipboard_manager/services/jev_triage_service.dart';

void main() {
  group('JevTriageService Tier 0 Tests', () {
    final service = JevTriageService.instance;

    test('Detects URLs', () {
      final verdict = service.classifyTier0('https://github.com/flutter/flutter');
      expect(verdict.category, equals('URL'));
      expect(verdict.confidence, greaterThan(0.9));
      expect(verdict.suggestedTags, contains('link'));
    });

    test('Detects JSON', () {
      final verdict = service.classifyTier0('{"name": "Flomaster", "version": 1}');
      expect(verdict.category, equals('DATA'));
      expect(verdict.confidence, greaterThan(0.9));
    });

    test('Detects code patterns', () {
      final verdict = service.classifyTier0(
          'function calculateTotal(price, tax) { return price + tax; }');
      expect(verdict.category, equals('CODE'));
      expect(verdict.confidence, greaterThan(0.8));
    });

    test('Detects OTP codes', () {
      final verdict = service.classifyTier0('839201');
      expect(verdict.category, equals('TRANSIENT'));
      expect(verdict.isTransient, isTrue);
    });

    test('Detects OpenAI API keys', () {
      final verdict = service.classifyTier0('sk-abc123def456ghi789jkl012mno345');
      expect(verdict.category, equals('CREDENTIAL'));
      expect(verdict.suggestedTags, contains('secret'));
    });

    test('Detects GitHub PATs', () {
      final verdict = service.classifyTier0(
          'ghp_abc123def456ghi789jkl012mno345pqr678');
      expect(verdict.category, equals('CREDENTIAL'));
    });

    test('Source-app aware: Terminal', () {
      final verdict = service.classifyTier0('ls -la /tmp', sourceApp: 'Terminal');
      expect(verdict.category, equals('CODE'));
      expect(verdict.suggestedTags, contains('terminal'));
    });

    test('Source-app aware: VS Code', () {
      final verdict =
          service.classifyTier0('some text', sourceApp: 'Visual Studio Code');
      expect(verdict.category, equals('CODE'));
      expect(verdict.suggestedTags, contains('editor'));
    });

    test('Source-app aware: Chrome', () {
      final verdict =
          service.classifyTier0('some text', sourceApp: 'Google Chrome');
      expect(verdict.category, equals('PROSE'));
      expect(verdict.suggestedTags, contains('web'));
    });

    test('Falls back to PROSE for long text', () {
      final longText = 'a' * 300;
      final verdict = service.classifyTier0(longText);
      expect(verdict.category, equals('PROSE'));
    });

    test('Falls back to MISC for short text', () {
      final verdict = service.classifyTier0('hello');
      expect(verdict.category, equals('MISC'));
      expect(verdict.confidence, lessThan(0.6));
    });

    test('Detects SQL code', () {
      final verdict =
          service.classifyTier0('SELECT * FROM users WHERE id = 1;');
      expect(verdict.category, equals('CODE'));
      expect(verdict.suggestedTags, contains('sql'));
    });

    test('Detects Python code', () {
      final verdict = service.classifyTier0(
          'def hello():\n    print("world")\n    return None');
      expect(verdict.category, equals('CODE'));
      expect(verdict.suggestedTags, contains('python'));
    });
  });

  group('S1 Gateway Triage Integration & Fallback Tests', () {
    final service = JevTriageService.instance;

    test('triage uses Tier 0 local classification when S1 is disabled', () async {
      final verdict = await service.triage(
        'https://example.com/docs',
        enableS1: false,
      );
      expect(verdict.category, equals('URL'));
      expect(verdict.confidence, greaterThanOrEqualTo(0.95));
      expect(verdict.suggestedTags, contains('link'));
    });

    test('triage cleanly falls back to Tier 0 when S1 endpoint is unreachable', () async {
      final verdict = await service.triage(
        'SELECT * FROM users WHERE id = 1;',
        enableS1: true,
        s1Endpoint: 'http://127.0.0.1:59999/v1/systemone', // unrouted local test port
        s1Model: 'default',
      );
      expect(verdict.category, equals('CODE'));
      expect(verdict.suggestedTags, contains('sql'));
    });

    test('classifyWithS1 returns null gracefully when server is offline without throwing', () async {
      final verdict = await service.classifyWithS1(
        content: 'plain text note',
        endpoint: 'http://127.0.0.1:59999/v1/decide',
      );
      expect(verdict, isNull);
    });

    test('default S1 endpoint points to standard S1-Gateway port 8299', () {
      expect(JevTriageService.defaultS1Endpoint, contains('8299'));
      expect(JevTriageService.defaultS1Endpoint, contains('/v1/systemone'));
    });

    test('PRIVACY: credentials are NEVER sent to S1 gateway even if enabled', () async {
      // Even if S1 is enabled and pointed to an unreachable port, credentials must be
      // resolved immediately by Tier 0 local regex without making an HTTP request
      final verdict = await service.triage(
        'sk-abc123def456ghi789jkl012mno345',
        enableS1: true,
        s1Endpoint: 'http://127.0.0.1:59999/v1/systemone',
      );
      expect(verdict.category, equals('CREDENTIAL'));
      expect(verdict.suggestedTags, contains('secret'));
      // Reason must be local, not S1 Gateway
      expect(verdict.reason, isNot(contains('S1 Gateway')));
    });

    test('PRIVACY: transient OTP codes are NEVER sent to S1 gateway even if enabled', () async {
      final verdict = await service.triage(
        '492817',
        enableS1: true,
        s1Endpoint: 'http://127.0.0.1:59999/v1/systemone',
      );
      expect(verdict.category, equals('TRANSIENT'));
      expect(verdict.isTransient, isTrue);
      expect(verdict.reason, isNot(contains('S1 Gateway')));
    });
  });
}
