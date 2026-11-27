import 'package:clipboard_manager/providers/settings_provider.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fake PocketBase that records settings writes so we can assert exactly what
/// gets persisted when the user switches providers.
class _RecordingPb extends PocketBaseService {
  _RecordingPb([Map<String, dynamic>? initial]) : _store = {...?initial};

  final Map<String, dynamic> _store;
  final List<MapEntry<String, dynamic>> writes = [];

  @override
  Future<void> initialize({String? url, String? dataDir}) async {}

  @override
  Future<Map<String, dynamic>> getAppSettings() async => {..._store};

  @override
  Future<void> updateAppSetting(String key, dynamic value) async {
    writes.add(MapEntry(key, value));
    _store[key] = value;
  }
}

SettingsProvider _provider(_RecordingPb pb) {
  final sp = SettingsProvider(pb);
  return sp;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('effectiveBaseUrl — presets ALWAYS own their endpoint', () {
    test('stale custom ai_base_url does NOT hijack a preset provider', () {
      final sp = _provider(_RecordingPb({
        'ai_provider': 'omniroute',
        'ai_base_url': 'http://homelab:20590/v1', // stale custom gateway value
      }));

      // Simulate what loadSettings() does from the DB.
      // ignore: invalid_use_of_protected_member
      sp.debugSeedFromSettings({
        'ai_provider': 'omniroute',
        'ai_base_url': 'http://homelab:20590/v1',
      });

      expect(sp.effectiveBaseUrl, 'http://127.0.0.1:20128/v1');
    });

    test('custom provider DOES use the stored base url', () {
      final sp = _provider(_RecordingPb());
      // ignore: invalid_use_of_protected_member
      sp.debugSeedFromSettings({
        'ai_provider': 'custom',
        'ai_base_url': 'http://homelab:20590/v1',
      });

      expect(sp.effectiveBaseUrl, 'http://homelab:20590/v1');
    });

    test('every preset resolves to its own endpoint even with stale url', () {
      const expected = {
        'ollama': 'http://127.0.0.1:11434/v1',
        'lmstudio': 'http://127.0.0.1:1234/v1',
        'omniroute': 'http://127.0.0.1:20128/v1',
        'vllm': 'http://127.0.0.1:8000/v1',
        'openai': 'https://api.openai.com/v1',
        'openrouter': 'https://openrouter.ai/api/v1',
      };

      for (final entry in expected.entries) {
        final sp = _provider(_RecordingPb());
        // ignore: invalid_use_of_protected_member
        sp.debugSeedFromSettings({
          'ai_provider': entry.key,
          'ai_base_url': 'http://stale-dead-host:9999/v1',
        });
        expect(sp.effectiveBaseUrl, entry.value,
            reason: 'preset ${entry.key} must own its endpoint');
      }
    });

    test('empty base url + preset still resolves (no crash)', () {
      final sp = _provider(_RecordingPb());
      // ignore: invalid_use_of_protected_member
      sp.debugSeedFromSettings({
        'ai_provider': 'ollama',
        'ai_base_url': '',
      });
      expect(sp.effectiveBaseUrl, 'http://127.0.0.1:11434/v1');
    });

    test('unknown provider with empty url falls back to openrouter', () {
      final sp = _provider(_RecordingPb());
      // ignore: invalid_use_of_protected_member
      sp.debugSeedFromSettings({
        'ai_provider': 'some-unknown',
        'ai_base_url': '',
      });
      expect(sp.effectiveBaseUrl, 'https://openrouter.ai/api/v1');
    });
  });

  group('setAiProvider — persists the preset endpoint (no stale drift)', () {
    test('switching to omniroute persists its preset url', () async {
      final pb = _RecordingPb({
        'ai_provider': 'custom',
        'ai_base_url': 'http://homelab:20590/v1',
      });
      final sp = _provider(pb);
      // ignore: invalid_use_of_protected_member
      sp.debugSeedFromSettings({
        'ai_provider': 'custom',
        'ai_base_url': 'http://homelab:20590/v1',
      });

      await sp.setAiProvider('omniroute');

      expect(sp.aiProvider, 'omniroute');
      // The provider field is written.
      expect(
        pb.writes.any((w) => w.key == 'ai_provider' && w.value == 'omniroute'),
        isTrue,
      );
      // AND the base url is rewritten to the preset so stored == resolved.
      final baseWrites =
          pb.writes.where((w) => w.key == 'ai_base_url').toList();
      expect(baseWrites, isNotEmpty,
          reason: 'switching to a preset must persist its endpoint');
      expect(baseWrites.last.value, 'http://127.0.0.1:20128/v1');
      expect(sp.effectiveBaseUrl, 'http://127.0.0.1:20128/v1');
    });

    test('custom provider keeps the existing base url (no overwrite)', () async {
      final pb = _RecordingPb();
      final sp = _provider(pb);
      // ignore: invalid_use_of_protected_member
      sp.debugSeedFromSettings({
        'ai_provider': 'omniroute',
        'ai_base_url': 'http://127.0.0.1:20128/v1',
      });

      await sp.setAiProvider('custom');

      expect(sp.aiProvider, 'custom');
      // custom is not in the preset map, so no base_url write happens.
      final baseWrites =
          pb.writes.where((w) => w.key == 'ai_base_url').toList();
      expect(baseWrites, isEmpty,
          reason: 'custom must not clobber a user-configured url');
    });
  });
}
