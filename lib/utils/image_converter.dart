import 'dart:typed_data';
import 'package:image/image.dart' as img;

/// Utility for clipboard image format conversions.
///
/// PNG→JPEG conversion saves ~80% storage when pasting screenshots —
/// the key differentiator our competitors don't offer (Maccy #1449 gap).
class ImageConverter {
  /// Converts a PNG image to JPEG format at the given [quality] (1-100).
  ///
  /// Returns the JPEG bytes, or null if conversion failed.
  static Uint8List? convertPngToJpeg(Uint8List pngBytes, {int quality = 85}) {
    try {
      final decoded = img.decodePng(pngBytes);
      if (decoded == null) return null;

      final jpegBytes = img.encodeJpg(decoded, quality: quality);
      return Uint8List.fromList(jpegBytes);
    } catch (e) {
      print('ImageConverter: PNG→JPEG conversion failed: $e');
      return null;
    }
  }

  /// Returns a human-readable size string (e.g., "1.2 MB").
  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  /// Computes the size savings from converting [originalBytes] to [convertedBytes].
  static double savingsPercent(int originalBytes, int convertedBytes) {
    if (originalBytes == 0) return 0.0;
    return ((originalBytes - convertedBytes) / originalBytes) * 100.0;
  }
}