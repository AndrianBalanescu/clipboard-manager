import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/services/diagnostics_service.dart';
import 'package:clipboard_manager/widgets/ocr_section.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The diagnostics service coalesces notifications on a 250ms timer; cancel
  // any pending tick so flutter_test's "Timer is still pending" invariant
  // stays clean across suites that run in the same process.
  setUp(() => DiagnosticsService.instance.cancelPendingNotify());
  tearDown(() => DiagnosticsService.instance.cancelPendingNotify());

  group('OcrSection', () {
    testWidgets('renders SizedBox.shrink for non-image files',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: OcrSection(
              fileUrl: 'document.pdf',
              itemId: 'test_id_123',
            ),
          ),
        ),
      );

      expect(find.byType(OcrSection), findsOneWidget);
      expect(find.text('OCR Text'), findsNothing);
    });

    testWidgets('recognizes valid image extensions',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: OcrSection(
              fileUrl: 'screenshot_12345.png',
              itemId: 'test_id_123',
            ),
          ),
        ),
      );

      // On macOS test runner, if OcrService is supported, it renders the card
      // without throwing URI parse errors
      expect(find.byType(OcrSection), findsOneWidget);
    });
  });
}
