import 'dart:typed_data';

import 'package:clipboard_manager/models/clipboard_item.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

/// Uploads fail until [failUploads] is cleared, mirroring a transient server
/// or network problem.
class _FailingPb extends PocketBaseService {
  bool failUploads;
  int uploadAttempts = 0;
  final List<String> uploadedFilenames = [];

  _FailingPb({required this.failUploads});

  @override
  Future<void> initialize({String? url, String? dataDir}) async {}

  @override
  Future<List<ClipboardItem>> getClipboardItems({
    int page = 1,
    int perPage = 200,
    String? filter,
    String? sort,
    String? search,
  }) async =>
      [];

  @override
  Future<ClipboardItem> createClipboardItemWithImage(
    Uint8List imageData,
    String filename,
  ) async {
    uploadAttempts++;
    if (failUploads) {
      throw Exception('simulated upload failure');
    }
    uploadedFilenames.add(filename);
    return ClipboardItem(
      id: 'img_$uploadAttempts',
      file: filename,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
  }
}

void main() {
  // Any non-empty byte payload works; the hashing is content-based.
  final image = Uint8List.fromList(List<int>.generate(64, (i) => i));
  final imageHash = md5.convert(image).toString();

  test('a successful upload is remembered and not uploaded twice', () async {
    final pb = _FailingPb(failUploads: false);
    final service = ClipboardService(pb);

    await service.processImageForTest(image, 'png');
    expect(pb.uploadAttempts, 1);
    expect(service.hasRememberedImage(imageHash), isTrue);

    // Same image again: dedup suppresses the duplicate upload.
    await service.processImageForTest(image, 'png');
    expect(pb.uploadAttempts, 1);
  });

  test('a failed upload is retried instead of being lost forever', () async {
    final pb = _FailingPb(failUploads: true);
    final service = ClipboardService(pb);

    await service.processImageForTest(image, 'png');

    expect(pb.uploadAttempts, 1);
    expect(
      service.hasRememberedImage(imageHash),
      isFalse,
      reason: 'a failed upload must not be marked as already saved',
    );

    // The server recovers; the same image must now be saved.
    pb.failUploads = false;
    await service.processImageForTest(image, 'png');

    expect(pb.uploadAttempts, 2);
    expect(pb.uploadedFilenames, hasLength(1));
    expect(service.hasRememberedImage(imageHash), isTrue);
  });
}
