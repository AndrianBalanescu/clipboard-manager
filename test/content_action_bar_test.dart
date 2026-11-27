import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/widgets/content_action_bar.dart';

void main() {
  Widget buildTestableWidget(Widget child) {
    return MaterialApp(
      home: Scaffold(
        body: child,
      ),
    );
  }

  group('ContentActionBar tests', () {
    testWidgets('renders copy button for raw text', (tester) async {
      await tester.pumpWidget(
        buildTestableWidget(
          const ContentActionBar(content: 'Just some text', isDark: false),
        ),
      );

      // Verify the existence of the Copy chip
      expect(find.byType(ActionChip), findsOneWidget);
      expect(find.text('Copy'), findsOneWidget);
    });

    testWidgets('renders URL action chips', (tester) async {
      await tester.pumpWidget(
        buildTestableWidget(
          const ContentActionBar(content: 'https://example.com', isDark: false),
        ),
      );

      expect(find.byType(ActionChip), findsNWidgets(2));
      expect(find.text('Open in Browser'), findsOneWidget);
      expect(find.text('Copy'), findsOneWidget);
    });

    testWidgets('renders Email action chips', (tester) async {
      await tester.pumpWidget(
        buildTestableWidget(
          const ContentActionBar(content: 'user@example.com', isDark: false),
        ),
      );

      expect(find.byType(ActionChip), findsNWidgets(2));
      expect(find.text('Compose Email'), findsOneWidget);
      expect(find.text('Copy'), findsOneWidget);
    });

    testWidgets('renders JSON action chips', (tester) async {
      await tester.pumpWidget(
        buildTestableWidget(
          const ContentActionBar(content: '{"key": "value"}', isDark: false),
        ),
      );

      expect(find.byType(ActionChip), findsNWidgets(4));
      expect(find.text('Format JSON'), findsOneWidget);
      expect(find.text('Validate JSON'), findsOneWidget);
      expect(find.text('Minify JSON'), findsOneWidget);
      expect(find.text('Copy'), findsOneWidget);
    });

    testWidgets('renders Code action chips', (tester) async {
      await tester.pumpWidget(
        buildTestableWidget(
          const ContentActionBar(
            content: '```dart\nvoid main() {}\n```',
            isDark: false,
          ),
        ),
      );

      expect(find.byType(ActionChip), findsNWidgets(2));
      expect(find.text('Copy Raw Code'), findsOneWidget);
      expect(find.text('Copy'), findsOneWidget);
    });
  });
}
