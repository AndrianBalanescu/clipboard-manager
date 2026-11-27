import 'package:clipboard_manager/providers/settings_provider.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:clipboard_manager/widgets/model_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// The goflow-style failure mode: a gateway exposing thousands of models.
/// The old `DropdownButtonFormField` built every item up front and froze the
/// pane; these checks prove the picker renders a window of rows instead.
void main() {
  testWidgets('picker reports the full catalog but builds only a window',
      (tester) async {
    final settings = SettingsProvider(PocketBaseService());
    settings.seedFetchedModels(
      List<String>.generate(5000, (i) => 'goflow/org-model-$i'),
    );
    final total = settings.allAvailableModelIds.length;
    expect(total, greaterThanOrEqualTo(5000));

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () =>
                      showModelPicker(context, current: 'goflow/org-model-0'),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // The catalog is known in full...
    expect(find.textContaining('$total available'), findsOneWidget);
    expect(find.text('ALL MODELS'), findsOneWidget);

    // ...but only a small window of rows is materialized.
    final built = find.byIcon(Icons.bolt_rounded).evaluate().length;
    expect(built, greaterThan(0), reason: 'no model rows were built');
    expect(built, lessThan(80),
        reason: 'picker materialized $built rows for a $total-model catalog');

    // Scrolling deep into the list must not overflow or throw.
    await tester.drag(find.byType(ListView).first, const Offset(0, -4000));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(
      find.byIcon(Icons.bolt_rounded).evaluate().length,
      lessThan(80),
      reason: 'row window grew after scrolling',
    );

    // Search narrows to the unique match and reports the count.
    await tester.enterText(find.byType(TextField), 'org-model-4999');
    await tester.pumpAndSettle();

    expect(find.textContaining('1 shown'), findsOneWidget);
    expect(find.text('goflow/org-model-4999'), findsOneWidget);
    expect(find.text('goflow/org-model-0'), findsNothing);

    // Selecting a row closes the picker.
    await tester.tap(find.text('goflow/org-model-4999'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('picker surfaces a failed fetch instead of staying silent',
      (tester) async {
    final settings = SettingsProvider(PocketBaseService());
    settings.seedFetchedModels(const ['goflow/solo-model']);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showModelPicker(context),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // A failed fetch must surface inside the picker, not vanish.
    settings.seedFetchModelsError('GET http://wrong.host:1/v1/models → '
        'HTTP 404 Not Found: {"error":"no route"}');
    await tester.pumpAndSettle();

    expect(find.text('Model fetch failed'), findsOneWidget);
    expect(find.byType(SelectableText), findsOneWidget);
    expect(find.text('goflow/solo-model'), findsOneWidget);

    // Dismissing the banner restores the clean state.
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pumpAndSettle();
    expect(find.text('Model fetch failed'), findsNothing);
    expect(find.text('goflow/solo-model'), findsOneWidget);
  });
}
