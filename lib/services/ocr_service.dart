import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Performs OCR on image data using the platform's native capabilities:
/// - macOS: Apple Vision framework (VNRecognizeTextRequest)
/// - Returns null/empty string if no text found or platform unavailable
class OcrService {
  static const _channel = MethodChannel('clipboard_app/ocr');

  /// Whether the current platform supports OCR
  static bool get isSupported => Platform.isMacOS;

  /// Extract text from image bytes. Returns null if OCR is unsupported
  /// on this platform.
  static Future<String?> extractText(Uint8List imageBytes) async {
    if (!isSupported) return null;

    try {
      // Must match the macOS handler in AppDelegate.swift, which only
      // implements "recognizeText" — any other name answers
      // FlutterMethodNotImplemented and OCR silently returns null.
      final result = await _channel.invokeMethod<String>(
        'recognizeText',
        {'imageBytes': imageBytes},
      );
      return result;
    } catch (e) {
      debugPrint('OCR extraction error: $e');
      rethrow;
    }
  }
}