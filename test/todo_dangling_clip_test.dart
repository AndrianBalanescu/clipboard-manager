import 'package:flutter_test/flutter_test.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';

/// Covers the retry branch in PocketBaseService.createTodo against the exact
/// error shape PocketBase returns when a relation points at a deleted record:
///
///   {"data":{"clip_id":{"code":"validation_missing_rel_records",...}},
///    "message":"Failed to create record.","status":400}
///
/// Verified against a live PocketBase 0.34 instance (creating a todo with a
/// non-existent clip_id returns that 400). The predicate must recognize exactly
/// that error and must not swallow any other failure.
ClientException _danglingClip() => ClientException(
      statusCode: 400,
      response: {
        'data': {
          'clip_id': {
            'code': 'validation_missing_rel_records',
            'message':
                'Failed to find all relation records with the provided ids.',
          },
        },
        'message': 'Failed to create record.',
        'status': 400,
      },
    );

void main() {
  group('PocketBaseService.isDanglingClipRelationError', () {
    test('recognizes the PocketBase missing-relation error', () {
      expect(
        PocketBaseService.isDanglingClipRelationError(
          _danglingClip(),
          'clip_gone',
        ),
        isTrue,
      );
    });

    test('ignores the same error when no clipId was sent', () {
      expect(
        PocketBaseService.isDanglingClipRelationError(_danglingClip(), null),
        isFalse,
      );
      expect(
        PocketBaseService.isDanglingClipRelationError(_danglingClip(), ''),
        isFalse,
      );
    });

    test('does not swallow unrelated 400 errors', () {
      final badStatus = ClientException(
        statusCode: 400,
        response: {
          'data': {
            'status': {'code': 'validation_invalid_value'},
          },
          'message': 'Failed to create record.',
          'status': 400,
        },
      );
      expect(
        PocketBaseService.isDanglingClipRelationError(badStatus, 'clip_1'),
        isFalse,
      );
      expect(
        PocketBaseService.isDanglingClipRelationError(
            Exception('offline'), 'clip_1'),
        isFalse,
      );
      expect(
        PocketBaseService.isDanglingClipRelationError(null, 'clip_1'),
        isFalse,
      );
    });
  });
}
