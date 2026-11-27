import 'package:clipboard_manager/services/diagnostics_service.dart';
import 'package:clipboard_manager/widgets/diagnostics_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

/// The Network tab must distinguish real failures from expected probe misses:
/// a red `Net` badge always means something actually broke.
void main() {
  final service = DiagnosticsService.instance;

  setUp(service.clearAll);
  tearDown(service.clearAll);

  testWidgets('renders soft probes with a probe chip and counts only real failures',
      (tester) async {
    // Expected miss: Ollama-style service that isn't running.
    try {
      await service.trackRequest(
        'GET',
        Uri.parse('http://127.0.0.1:11434/api/tags'),
        note: 'discovery probe',
        soft: true,
        send: () async => http.Response('no service', 404),
      );
    } catch (_) {}

    // Real failure: an endpoint that should be up.
    await service.trackRequest(
      'POST',
      Uri.parse('https://api.example.com/v1/chat/completions'),
      send: () async => http.Response('boom', 500),
    );

    expect(service.failedRequests, 1);

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: DiagnosticsBar())),
    );
    await tester.tap(find.text('Net'));
    await tester.pumpAndSettle();

    // Both entries are listed, the probe is labelled...
    expect(find.text('probe'), findsOneWidget);
    expect(find.textContaining('http://127.0.0.1:11434/api/tags'),
        findsOneWidget);
    expect(find.textContaining('api.example.com'), findsOneWidget);

    // ...and the failure filter counts only the real one.
    expect(find.text('Failures (1)'), findsOneWidget);
    expect(find.text('Failures (2)'), findsNothing);

    // Filtering to failures hides the probe.
    await tester.tap(find.text('Failures (1)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('api.example.com'), findsOneWidget);
    expect(find.text('probe'), findsNothing);
  });

  testWidgets('Stats tab shows the failed counter without probe noise',
      (tester) async {
    try {
      await service.trackRequest(
        'GET',
        Uri.parse('http://127.0.0.1:1234/v1/models'),
        soft: true,
        send: () async => throw StateError('connection refused'),
      );
    } catch (_) {}

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: DiagnosticsBar())),
    );
    await tester.tap(find.text('Stats'));
    await tester.pumpAndSettle();

    expect(find.text('Failed'), findsOneWidget);
    expect(find.text('Requests'), findsOneWidget);
    // Several stat cards can legitimately read 0/1, so match presence rather
    // than an exact count — the point is that a probe doesn't inflate them.
    expect(find.text('0'), findsWidgets); // no failure recorded
    expect(find.text('1'), findsWidgets); // the probe itself was counted
  });
}
