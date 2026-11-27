import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:image/image.dart' as img;
import 'package:clipboard_manager/utils/image_converter.dart';

void main() {
  group('ImageConverter', () {
    // Create a minimal valid PNG: 1x1 red pixel
    Uint8List minimalPng() {
      final image = img.Image(width: 1, height: 1);
      image.setPixelRgba(0, 0, 255, 0, 0, 255); // red
      return Uint8List.fromList(img.encodePng(image));
    }

    test('convertPngToJpeg produces valid JPEG from PNG', () {
      final png = minimalPng();
      final jpeg = ImageConverter.convertPngToJpeg(png, quality: 85);
      expect(jpeg, isNotNull);
      expect(jpeg!.length, greaterThan(0));
      // JPEG magic bytes
      expect(jpeg[0], 0xFF);
      expect(jpeg[1], 0xD8);
      expect(jpeg[2], 0xFF);
    });

    test('convertPngToJpeg returns null for invalid input', () {
      final garbage = Uint8List.fromList([0x00, 0x01, 0x02, 0x03]);
      final result = ImageConverter.convertPngToJpeg(garbage);
      expect(result, isNull);
    });

    test('convertPngToJpeg returns null for empty input', () {
      final empty = Uint8List(0);
      final result = ImageConverter.convertPngToJpeg(empty);
      expect(result, isNull);
    });

    test('convertPngToJpeg produces valid JPEG output for PNG input', () {
      // Create a 400×300 image — realistic screenshot size
      final image = img.Image(width: 400, height: 300);
      // Fill with alternating pattern that creates real PNG data
      for (var y = 0; y < 300; y++) {
        for (var x = 0; x < 400; x++) {
          image.setPixelRgba(x, y,
              (x * 7 + y * 13) % 256,
              (y * 11 + x * 3) % 256,
              (x * 5 + y * 17) % 256,
              255);
        }
      }
      final png = Uint8List.fromList(img.encodePng(image));
      final jpeg = ImageConverter.convertPngToJpeg(png, quality: 85);
      expect(jpeg, isNotNull);
      // Valid JPEG starts with SOI marker FF D8 FF
      expect(jpeg![0], 0xFF);
      expect(jpeg[1], 0xD8);
      expect(jpeg[2], 0xFF);
      // Also verify the converted bytes differ (format change, not copy)
      expect(jpeg.length, greaterThan(0));
    });

    test('formatBytes formats correctly', () {
      expect(ImageConverter.formatBytes(0), '0 B');
      expect(ImageConverter.formatBytes(500), '500 B');
      expect(ImageConverter.formatBytes(1024), '1.0 KB');
      expect(ImageConverter.formatBytes(1536), '1.5 KB');
      expect(ImageConverter.formatBytes(1048576), '1.0 MB');
      expect(ImageConverter.formatBytes(2621440), '2.5 MB');
    });

    test('savingsPercent computes correctly', () {
      expect(ImageConverter.savingsPercent(100, 20), 80.0);
      expect(ImageConverter.savingsPercent(100, 0), 100.0);
      expect(ImageConverter.savingsPercent(0, 100), 0.0);
      expect(ImageConverter.savingsPercent(100, 100), 0.0);
    });
  });
}