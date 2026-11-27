import 'dart:convert';
import 'dart:io';

import 'package:clipboard_manager/services/ai_endpoint_service.dart';
import 'package:clipboard_manager/services/diagnostics_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Exercises the shared "Test Connection" / per-model test prober against a
/// real local HTTP server: success payload, error payload, transport failure
/// and base-URL normalization. This is the code path behind every ⚡ button in
/// the AI settings, so it must report failures instead of throwing.
void main() {
  late HttpServer server;
  Future<void> Function(HttpRequest request)? handler;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      final current = handler;
      if (current == null) {
        request.response.statusCode = 500;
        request.response.write('no handler');
        request.response.close();
        return;
      }
      current(request);
    });
    DiagnosticsService.instance.clearAll();
  });

  tearDown(() async {
    handler = null;
    await server.close(force: true);
    DiagnosticsService.instance.clearAll();
  });

  String baseUrl() => 'http://127.0.0.1:${server.port}/v1';

  group('AiEndpointService.chatCompletionUrl', () {
    test('appends the leaf path without losing /v1', () {
      expect(
        AiEndpointService.chatCompletionUrl('http://host:20590/v1'),
        'http://host:20590/v1/chat/completions',
      );
      expect(
        AiEndpointService.chatCompletionUrl('http://host:20590/v1/'),
        'http://host:20590/v1/chat/completions',
      );
      expect(
        AiEndpointService.chatCompletionUrl('http://host:20590'),
        'http://host:20590/v1/chat/completions',
      );
      expect(
        AiEndpointService.chatCompletionUrl(
            'http://host:20590/v1/chat/completions'),
        'http://host:20590/v1/chat/completions',
      );
      expect(AiEndpointService.chatCompletionUrl('  '), '');
    });
  });

  group('AiEndpointService.testModel', () {
    test('succeeds and reports the reply and latency', () async {
      handler = (request) async {
        final body = jsonDecode(await utf8.decoder.bind(request).join());
        expect(body['model'], 'org/model-x');
        expect((body['messages'] as List), isNotEmpty);

        request.response.statusCode = 200;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({
          'choices': [
            {
              'message': {'content': 'OK'}
            }
          ]
        }));
        await request.response.close();
      };

      final result = await AiEndpointService.instance.testModel(
        baseUrl: baseUrl(),
        apiKey: '',
        model: 'org/model-x',
      );

      expect(result.ok, isTrue);
      expect(result.model, 'org/model-x');
      expect(result.message, contains('org/model-x'));
      expect(result.message, contains('ms'));
      expect(result.details, contains('"OK"'));
      expect(result.durationMs, greaterThanOrEqualTo(0));

      // The exchange is visible in the Network tab.
      final entry = DiagnosticsService.instance.network.first;
      expect(entry.statusCode, 200);
      expect(entry.method, 'POST');
      expect(entry.note, contains('org/model-x'));
    });

    test('surfaces the server error message on a non-200 response', () async {
      handler = (request) async {
        request.response.statusCode = 404;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
            jsonEncode({'error': {'message': 'model not found'}}));
        await request.response.close();
      };

      final result = await AiEndpointService.instance.testModel(
        baseUrl: baseUrl(),
        apiKey: '',
        model: 'missing/model',
      );

      expect(result.ok, isFalse);
      expect(result.message, contains('HTTP 404'));
      expect(result.details, contains('model not found'));

      // Recorded in the Network tab; a local endpoint also gets the native
      // /api/generate probe, so there may be two failed attempts.
      final entry = DiagnosticsService.instance.network.first;
      expect(entry.statusCode, 404);
      expect(entry.failed, isTrue);
      expect(DiagnosticsService.instance.failedRequests,
          greaterThanOrEqualTo(1));
      expect(DiagnosticsService.instance.network.length,
          greaterThanOrEqualTo(1));
    });

    test('falls back to the raw body when the error is not JSON', () async {
      handler = (request) async {
        request.response.statusCode = 502;
        request.response.write('<html>bad gateway</html>');
        await request.response.close();
      };

      final result = await AiEndpointService.instance.testModel(
        baseUrl: baseUrl(),
        apiKey: '',
        model: 'any',
      );

      expect(result.ok, isFalse);
      expect(result.details, contains('bad gateway'));
    });

    test('reports a transport failure instead of throwing', () async {
      final deadPort = server.port;
      await server.close(force: true);

      final result = await AiEndpointService.instance.testModel(
        baseUrl: 'http://127.0.0.1:$deadPort/v1',
        apiKey: '',
        model: 'any',
      );

      expect(result.ok, isFalse);
      expect(result.message, contains('Connection failed'));
      expect(result.details, isNotEmpty);

      // The failed attempt is recorded for the Network tab.
      expect(DiagnosticsService.instance.failedRequests,
          greaterThanOrEqualTo(1));
      expect(
        DiagnosticsService.instance.network.any((e) => e.error != null),
        isTrue,
      );
    });

    test('only probes the native /api/generate protocol on local hosts', () {
      expect(AiEndpointService.isLocalBaseUrl('http://127.0.0.1:11434/v1'),
          isTrue);
      expect(AiEndpointService.isLocalBaseUrl('http://localhost:1234/v1'),
          isTrue);
      expect(AiEndpointService.isLocalBaseUrl('http://[::1]:8000/v1'), isTrue);
      expect(AiEndpointService.isLocalBaseUrl('https://api.openai.com/v1'),
          isFalse);
      expect(
          AiEndpointService.isLocalBaseUrl('http://homelab:20590/v1'), isFalse);
      expect(AiEndpointService.isLocalBaseUrl(''), isTrue);
    });

    test('validates missing base URL and model before any request', () async {
      final noUrl = await AiEndpointService.instance.testModel(
        baseUrl: '',
        apiKey: '',
        model: 'm',
      );
      expect(noUrl.ok, isFalse);
      expect(noUrl.message, contains('Base URL is required'));

      final noModel = await AiEndpointService.instance.testModel(
        baseUrl: baseUrl(),
        apiKey: '',
        model: '',
      );
      expect(noModel.ok, isFalse);
      expect(noModel.message, contains('No model selected'));

      expect(DiagnosticsService.instance.network, isEmpty);
    });

    test('sends the bearer token when an API key is configured', () async {
      String? authHeader;
      handler = (request) async {
        authHeader = request.headers.value('authorization');
        request.response.statusCode = 200;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({
          'choices': [
            {
              'message': {'content': 'OK'}
            }
          ]
        }));
        await request.response.close();
      };

      final result = await AiEndpointService.instance.testModel(
        baseUrl: baseUrl(),
        apiKey: 'secret-key-123',
        model: 'org/model-x',
      );

      expect(result.ok, isTrue);
      expect(authHeader, 'Bearer secret-key-123');

      // The API key must not leak into the recorded request.
      final entry = DiagnosticsService.instance.network.first;
      expect(entry.url, isNot(contains('secret-key-123')));
    });
  });
}
