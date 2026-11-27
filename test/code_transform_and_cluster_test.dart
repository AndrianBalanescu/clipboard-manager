import 'package:test/test.dart';
import 'package:clipboard_manager/services/code_transform_service.dart';
import 'package:clipboard_manager/services/secret_redaction_service.dart';
import 'package:clipboard_manager/services/history_cluster_service.dart';
import 'package:clipboard_manager/models/clipboard_item.dart';

void main() {
  group('CodeTransformService Tests', () {
    final transform = CodeTransformService.instance;

    test('Converts JSON to TypeScript interfaces', () {
      const jsonStr = '{"id": 123, "name": "Alice", "active": true, "meta": {"role": "admin"}}';
      final ts = transform.jsonToTypeScript(jsonStr, rootName: 'User');

      expect(ts, contains('export interface User'));
      expect(ts, contains('id: number;'));
      expect(ts, contains('name: string;'));
      expect(ts, contains('active: boolean;'));
      expect(ts, contains('meta: Meta;'));
    });

    test('Converts JSON to Dart Model', () {
      const jsonStr = '{"title": "Test Item", "count": 42, "isDone": false}';
      final dartCode = transform.jsonToDart(jsonStr, className: 'Task');

      expect(dartCode, contains('class Task'));
      expect(dartCode, contains('final String? title;'));
      expect(dartCode, contains('final int? count;'));
      expect(dartCode, contains('final bool? isDone;'));
      expect(dartCode, contains('factory Task.fromJson'));
      expect(dartCode, contains('Map<String, dynamic> toJson'));
    });

    test('Converts JSON to SQL Table Schema', () {
      const jsonStr = '{"username": "flomaster", "score": 99.5, "verified": true}';
      final sql = transform.jsonToSql(jsonStr, tableName: 'users');

      expect(sql, contains('CREATE TABLE IF NOT EXISTS users'));
      expect(sql, contains('"username" TEXT'));
      expect(sql, contains('"score" REAL'));
      expect(sql, contains('"verified" BOOLEAN'));
    });

    test('Converts cURL to JavaScript Fetch', () {
      const curl = 'curl -X POST https://api.example.com/items -H "Content-Type: application/json" -d \'{"name":"Test"}\'';
      final fetchCode = transform.curlToFetch(curl);

      expect(fetchCode, contains('fetch("https://api.example.com/items"'));
      expect(fetchCode, contains('method: "POST"'));
      expect(fetchCode, contains('"Content-Type": "application/json"'));
    });

    test('Decodes JWT Payload', () {
      // Standard JWT with payload {"sub":"1234567890","name":"John Doe","iat":1516239022}
      const jwt = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIiwiaWF0IjoxNTE2MjM5MDIyfQ.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c';
      final payload = transform.decodeJwt(jwt);

      expect(payload, isNotNull);
      expect(payload!['name'], equals('John Doe'));
      expect(payload['sub'], equals('1234567890'));
    });

    test('Formats Unix Epoch Timestamps', () {
      final formatted = transform.formatEpochTimestamp('1700000000');
      expect(formatted, isNotNull);
      expect(formatted, contains('2023-11-14'));
      expect(formatted, contains('UTC'));
    });
  });

  group('SecretRedactionService Tests', () {
    final secrets = SecretRedactionService.instance;

    test('Detects OpenAI API Keys and Redacts Them', () {
      const text = 'my openai key is sk-proj-123456789012345678901234567890123456789012';
      expect(secrets.containsSensitiveSecrets(text), isTrue);

      final redacted = secrets.redactSecrets(text);
      expect(redacted, isNot(contains('sk-proj-123456789012345678901234567890123456789012')));
      expect(redacted, contains('[REDACTED]'));
    });

    test('Detects GitHub PATs and Redacts Them', () {
      const text = 'token = "ghp_123456789012345678901234567890123456"';
      expect(secrets.containsSensitiveSecrets(text), isTrue);

      final redacted = secrets.redactSecrets(text);
      expect(redacted, isNot(contains('ghp_123456789012345678901234567890123456')));
      expect(redacted, contains('[REDACTED]'));
    });

    test('Leaves harmless text unredacted', () {
      const text = 'Hello world! Just some regular code: const x = 10;';
      expect(secrets.containsSensitiveSecrets(text), isFalse);
      expect(secrets.redactSecrets(text), equals(text));
    });
  });

  group('HistoryClusterService Tests', () {
    final clusterService = HistoryClusterService.instance;

    test('Clusters iterative edits and near duplicates', () {
      final now = DateTime.now();
      final items = [
        ClipboardItem(id: '1', text: 'function calculateTotal(price, tax) { return price + tax; }', createdAt: now, updatedAt: now),
        ClipboardItem(id: '2', text: 'function calculateTotal(price, tax, discount) { return price + tax - discount; }', createdAt: now, updatedAt: now),
        ClipboardItem(id: '3', text: 'function calculateTotal(price, tax, discount, coupon) { return price + tax - discount; }', createdAt: now, updatedAt: now),
        ClipboardItem(id: '4', text: 'Unrelated distinct note about shopping list', createdAt: now, updatedAt: now),
      ];

      final analysis = clusterService.analyze(items);
      expect(analysis.editClusters.isNotEmpty, isTrue);
      expect(analysis.totalScanned, equals(4));
    });

    test('Isolates exact duplicates and transient secrets', () {
      final now = DateTime.now();
      final items = [
        ClipboardItem(id: '1', text: 'Duplicate message', createdAt: now, updatedAt: now),
        ClipboardItem(id: '2', text: 'Duplicate message', createdAt: now, updatedAt: now),
        ClipboardItem(id: '3', text: '839201', createdAt: now, updatedAt: now), // 6-digit OTP
      ];

      final analysis = clusterService.analyze(items);
      expect(analysis.exactDuplicates.length, equals(1));
      expect(analysis.transientSecrets.length, equals(1));
    });
  });
}
