import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:clipboard_manager/providers/view_provider.dart';
import 'package:clipboard_manager/screens/settings_window_content.dart';
import 'package:clipboard_manager/providers/settings_provider.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/services/shortcut_service.dart';

/// A lightweight mock of the PocketBase service that records the calls
/// relevant to the retention settings workflow.
class MockPocketBaseServiceRetention extends PocketBaseService {
  String? updatedKey;
  dynamic updatedValue;
  int? deleteOlderDays;

  @override
  Future<void> initialize({String? url, String? dataDir}) async {}

  @override
  Future<void> updateAppSetting(String key, dynamic value) async {
    updatedKey = key;
    updatedValue = value;
  }

  @override
  Future<int> deleteClipboardItemsOlderThan(int days) async {
    deleteOlderDays = days;
    return 0;
  }

  @override
  Future<dynamic> getAppSetting(String key) async {
    if (key == 'history_limit') return 500;
    if (key == 'retention_days') return 0;
    return null;
  }

  @override
  Future<Map<String, dynamic>> getAppSettings() async => {
        'ai_enabled': true,
        'ai_provider': 'openrouter',
        'openrouter_api_key': 'test-key',
        'ai_model': 'test-model',
        'history_limit': 500,
        'retention_days': 0,
      };
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('Retention chips update provider and persist setting',
      (WidgetTester tester) async {
    final mockPb = MockPocketBaseServiceRetention();
    final provider = ClipboardProvider(mockPb, MockClipboardService(mockPb));
    final settingsProvider = SettingsProvider(mockPb);

    final viewProvider = ViewProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settingsProvider),
          ChangeNotifierProvider<ClipboardProvider>.value(value: provider),
          ChangeNotifierProvider<ViewProvider>.value(value: viewProvider),
          // The General pane's launch-at-login toggle reads this provider.
          ChangeNotifierProvider<ShortcutService>.value(
              value: ShortcutService(ownsNativeRegistration: false)),
        ],
        child: const MaterialApp(home: SettingsWindowContent()),
      ),
    );
    await tester.pumpAndSettle();

    // Switch to the History & Data pane where retention chips live.
    await tester.tap(find.text('History & Data'));
    await tester.pumpAndSettle();

    // Default is 0 days -> 'Off' chip selected.
    expect(find.text('Off'), findsOneWidget);

    // Tap the 30-day chip.
    final chip = find.widgetWithText(ChoiceChip, '30 d');
    expect(chip, findsOneWidget);
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pumpAndSettle();

    // The provider persisted the update.
    expect(provider.retentionDays, equals(30));
    expect(mockPb.updatedKey, equals('retention_days'));
    expect(mockPb.updatedValue, equals(30));
    // The provider also triggers cleanup of old items.
    expect(mockPb.deleteOlderDays, equals(30));
  });
}

// Minimal ClipboardService mock to satisfy the provider; no operation needed.
class MockClipboardService extends ClipboardService {
  MockClipboardService(super.pb);
  @override
  void startMonitoring({Duration interval = const Duration(seconds: 1)}) {}
  @override
  Future<void> copyToClipboard(String content) async {}
}