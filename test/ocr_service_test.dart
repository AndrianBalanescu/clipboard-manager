import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/services/ocr_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('OcrService', () {
    test('isSupported matches the current platform', () {
      expect(OcrService.isSupported, Platform.isMacOS);
    });

    test('extractText handles platform channel gracefully', () async {
      const channel = MethodChannel('clipboard_app/ocr');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall methodCall) async {
        if (methodCall.method == 'extractText') {
          return 'Extracted OCR Text Content';
        }
        return null;
      });

      final result = await OcrService.extractText(Uint8List(8));
      if (Platform.isMacOS) {
        expect(result, 'Extracted OCR Text Content');
      } else {
        expect(result, isNull);
      }

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('extractText handles channel exceptions without crashing', () async {
      const channel = MethodChannel('clipboard_app/ocr');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall methodCall) async {
        throw PlatformException(code: 'OCR_ERROR', message: 'Vision request failed');
      });

      final result = await OcrService.extractText(Uint8List(8));
      expect(result, isNull);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
  });
}
