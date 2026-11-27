import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/services/vector_search_service.dart';
import 'package:clipboard_manager/services/agent_discovery_service.dart';
import 'package:clipboard_manager/services/rerank_service.dart';

void main() {
  final now = DateTime.now();

  group('VectorSearchService Math & Ranking', () {
    final service = VectorSearchService.instance;

    test('cosine similarity computes 1.0 for identical vectors', () {
      final a = [1.0, 2.0, 3.0];
      final b = [1.0, 2.0, 3.0];
      final sim = VectorSearchService.cosineSimilarity(a, b);
      expect((sim - 1.0).abs(), lessThan(1e-5));
      expect((service.computeCosineSimilarity(a, b) - 1.0).abs(), lessThan(1e-5));
    });

    test('cosine similarity computes 0.0 for orthogonal vectors', () {
      final a = [1.0, 0.0];
      final b = [0.0, 1.0];
      final sim = VectorSearchService.cosineSimilarity(a, b);
      expect((sim - 0.0).abs(), lessThan(1e-5));
    });

    test('cosine similarity computes -1.0 for opposite vectors', () {
      final a = [1.0, 2.0];
      final b = [-1.0, -2.0];
      final sim = VectorSearchService.cosineSimilarity(a, b);
      expect((sim - (-1.0)).abs(), lessThan(1e-5));
    });

    test('cosine similarity returns 0.0 for zero vectors or mismatched lengths', () {
      expect(VectorSearchService.cosineSimilarity([0.0, 0.0], [1.0, 1.0]), 0.0);
      expect(VectorSearchService.cosineSimilarity([1.0], [1.0, 2.0]), 0.0);
      expect(VectorSearchService.cosineSimilarity([], []), 0.0);
    });

    test('ClipboardItem reads embedding from ai._embedding', () {
      final itemWithEmb = ClipboardItem(
        id: 'clip-1',
        text: 'Hello world',
        createdAt: now,
        updatedAt: now,
        ai: {
          'title': 'Greeting',
          '_embedding': [0.1, 0.2, 0.3],
        },
      );
      expect(itemWithEmb.embedding, isNotNull);
      expect(itemWithEmb.embedding, equals([0.1, 0.2, 0.3]));

      final itemWithoutEmb = ClipboardItem(
        id: 'clip-2',
        text: 'No embedding',
        createdAt: now,
        updatedAt: now,
        ai: {'title': 'Plain'},
      );
      expect(itemWithoutEmb.embedding, isNull);
    });

    test('rankItems sorts candidates by similarity score above minScore threshold', () {
      final query = [1.0, 0.0, 0.0];

      final itemClose = ClipboardItem(
        id: 'item-close',
        text: 'Close item',
        createdAt: now,
        updatedAt: now,
        ai: {
          '_embedding': [0.9, 0.1, 0.0],
        },
      );

      final itemFar = ClipboardItem(
        id: 'item-far',
        text: 'Far item',
        createdAt: now,
        updatedAt: now,
        ai: {
          '_embedding': [0.4, 0.8, 0.0],
        },
      );

      final itemNegative = ClipboardItem(
        id: 'item-neg',
        text: 'Negative item',
        createdAt: now,
        updatedAt: now,
        ai: {
          '_embedding': [-1.0, 0.0, 0.0],
        },
      );

      final itemNoEmb = ClipboardItem(
        id: 'item-none',
        text: 'No embedding',
        createdAt: now,
        updatedAt: now,
      );

      final ranked = service.rankItems(
        query,
        [itemFar, itemNoEmb, itemClose, itemNegative],
        minScore: 0.2,
      );

      expect(ranked.length, 2);
      expect(ranked.first.item.id, 'item-close');
      expect(ranked.first.score, greaterThan(0.9));
      expect(ranked.last.item.id, 'item-far');
    });
  });

  group('RerankService candidates logic', () {
    test('rerank returns original items if query is empty or items are empty', () async {
      final items = [
        ClipboardItem(id: '1', text: 'First', createdAt: now, updatedAt: now),
        ClipboardItem(id: '2', text: 'Second', createdAt: now, updatedAt: now),
      ];

      final emptyQueryResults = await RerankService.instance.rerank(
        query: '',
        items: items,
        endpoint: 'http://127.0.0.1:11434/v1/rerank',
      );
      expect(emptyQueryResults.length, 2);
      expect(emptyQueryResults.first.item.id, '1');

      final emptyItemsResults = await RerankService.instance.rerank(
        query: 'search',
        items: [],
        endpoint: 'http://127.0.0.1:11434/v1/rerank',
      );
      expect(emptyItemsResults, isEmpty);
    });
  });

  group('AgentDiscoveryService Presets & Types', () {
    test('DiscoveredAgent properties work as expected', () {
      const server = DiscoveredAgent(
        id: 'ollama',
        name: 'Ollama',
        description: 'Local server',
        type: AgentType.localServer,
        baseUrl: 'http://127.0.0.1:11434',
        isRunning: true,
        availableModels: ['llama3.2', 'qwen2.5-coder'],
      );

      expect(server.isServer, isTrue);
      expect(server.isEnvironment, isFalse);
      expect(server.isRunning, isTrue);
      expect(server.availableModels.length, 2);

      const cli = DiscoveredAgent(
        id: 'claude',
        name: 'Claude Code',
        description: 'Anthropic CLI',
        type: AgentType.installedCli,
        isInstalled: true,
      );

      expect(cli.isServer, isFalse);
      expect(cli.isEnvironment, isTrue);
      expect(cli.isInstalled, isTrue);
    });
  });
}
