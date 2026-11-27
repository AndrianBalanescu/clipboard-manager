import 'package:clipboard_manager/utils/curl_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CurlParser.parse', () {
    test('parses a full OpenAI-compatible chat completion command', () {
      const command = '''
curl --fail-with-body --silent --show-error 'http://homelab:20590/v1/chat/completions' \\
  -H 'Authorization: Bearer gf-20590' \\
  -H 'Content-Type: application/json' \\
  --data-raw '{"model":"hypermini/minicpm5-2b","messages":[{"role":"user","content":"hi"}]}'
''';

      final parsed = CurlParser.parse(command);

      expect(parsed, isNotNull);
      expect(parsed!.url, 'http://homelab:20590/v1/chat/completions');
      expect(parsed.baseUrl, 'http://homelab:20590/v1');
      expect(parsed.method, 'POST');
      expect(parsed.bearerToken, 'gf-20590');
      expect(parsed.model, 'hypermini/minicpm5-2b');
      expect(parsed.headers['Content-Type'], 'application/json');
      expect(parsed.isValid, isTrue);
    });

    test('keeps the origin when the URL has no /v1 suffix', () {
      final parsed =
          CurlParser.parse("curl -X POST http://127.0.0.1:11434/api/generate");

      expect(parsed, isNotNull);
      expect(parsed!.baseUrl, 'http://127.0.0.1:11434');
      expect(parsed.method, 'POST');
    });

    test('derives base url from a /models listing', () {
      expect(
        CurlParser.baseUrlFromUrl('https://openrouter.ai/api/v1/models'),
        'https://openrouter.ai/api/v1',
      );
      expect(
        CurlParser.baseUrlFromUrl('http://host:9000/v1/chat/completions/'),
        'http://host:9000/v1',
      );
      expect(
        CurlParser.baseUrlFromUrl('http://host:9000/v1'),
        'http://host:9000/v1',
      );
    });

    test('returns null when no URL is present', () {
      expect(CurlParser.parse('curl --help'), isNull);
      expect(CurlParser.parse('   '), isNull);
    });

    test('handles double quoted headers and GET without body', () {
      final parsed =
          CurlParser.parse('curl -H "Authorization: Bearer abc123" http://a.b:1/v1');

      expect(parsed, isNotNull);
      expect(parsed!.bearerToken, 'abc123');
      expect(parsed.method, 'GET');
      expect(parsed.model, isNull);
    });

    test('tokenizer honors quoting and line continuations', () {
      final tokens = CurlParser.tokenize("echo 'a b' \\\n  \"c d\" e");
      expect(tokens, ['echo', 'a b', 'c d', 'e']);
    });

    test('tokenizes JSON bodies containing spaces', () {
      const command =
          "curl http://host.x/v1/chat/completions -H 'Content-Type: application/json' "
          "--data-raw '{\"model\":\"m 1\"}'";
      final parsed = CurlParser.parse(command);

      expect(parsed, isNotNull);
      expect(parsed!.model, 'm 1');
      expect(parsed.baseUrl, 'http://host.x/v1');
    });

    test('skips flag values without swallowing the URL', () {
      final parsed = CurlParser.parse('curl -m 30 --retry 2 http://host.x:1/v1');
      expect(parsed, isNotNull);
      expect(parsed!.url, 'http://host.x:1/v1');
      expect(parsed.baseUrl, 'http://host.x:1/v1');
    });
  });
}
