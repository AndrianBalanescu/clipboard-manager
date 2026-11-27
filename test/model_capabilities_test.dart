import 'package:clipboard_manager/utils/model_capabilities.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ModelCapabilities.infer', () {
    test('always includes text', () {
      expect(ModelCapabilities.infer('anything'), contains('text'));
    });

    test('detects vision from id heuristics', () {
      expect(ModelCapabilities.infer('Qwen/Qwen2.5-VL-7B-Instruct'),
          contains('vision'));
      expect(ModelCapabilities.infer('openai/gpt-4o-mini'), contains('vision'));
      expect(ModelCapabilities.infer('minicpm-v-2.6'), contains('vision'));
    });

    test('detects embedding models and drops chat-only modalities', () {
      final caps = ModelCapabilities.infer('BAAI/bge-m3');
      expect(caps, contains('embedding'));
      expect(caps, isNot(contains('vision')));
    });

    test('detects reasoning models', () {
      expect(ModelCapabilities.infer('deepseek/deepseek-r1'),
          contains('reasoning'));
      expect(ModelCapabilities.infer('qwen3-32b-thinking'), contains('reasoning'));
    });

    test('reads OpenRouter style input/output modalities', () {
      final caps = ModelCapabilities.infer('vendor/model', {
        'architecture': {
          'input_modalities': ['text', 'image'],
          'output_modalities': ['text'],
        },
        'supported_parameters': ['tools', 'reasoning'],
      });

      expect(caps, contains('vision'));
      expect(caps, contains('tools'));
      expect(caps, contains('reasoning'));
      expect(caps, isNot(contains('image_gen')));
    });

    test('reads LM Studio arrow modality text->text+image as generation', () {
      final caps = ModelCapabilities.infer('local/model', {
        'architecture': {
          'modality': 'text->text+image',
        },
      });

      expect(caps, contains('image_gen'));
      expect(caps, contains('text'));
    });

    test('reads llama.cpp capabilities list', () {
      final caps = ModelCapabilities.infer('local/chat', {
        'capabilities': ['completion', 'tools'],
      });
      expect(caps, contains('tools'));
    });

    test('orders output by the canonical capability order', () {
      final ordered =
          ModelCapabilities.ordered({'reasoning', 'text', 'vision'});
      expect(ordered, ['text', 'vision', 'reasoning']);
    });
  });
}
