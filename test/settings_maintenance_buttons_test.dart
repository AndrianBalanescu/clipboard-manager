import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clipboard_manager/providers/clipboard_provider.dart';
import 'package:clipboard_manager/providers/settings_provider.dart';
import 'package:clipboard_manager/providers/view_provider.dart';
import 'package:clipboard_manager/screens/settings_window_content.dart';
import 'package:clipboard_manager/services/clipboard_service.dart';
import 'package:clipboard_manager/services/pocketbase_service.dart';
import 'package:clipboard_manager/services/shortcut_service.dart';
import 'package:clipboard_manager/utils/theme.dart';

class _MockPocketBase extends PocketBaseService {
  @override
  Future<void> initialize({String? url, String? dataDir}) async {}

  @override
  Future<dynamic> getAppSetting(String key) async => null;

  @override
  Future<Map<String, dynamic>> getAppSettings() async => {
        'history_limit': 500,
        'retention_days': 0,
        'ai_enabled': false,
      };
}

Widget _buildSettingsApp({required ThemeData theme}) {
  final mockPb = _MockPocketBase();
  final cs = ClipboardService(mockPb);
  final cp = ClipboardProvider(
    mockPb,
    cs,
    startMonitoring: false,
  );
  final sp = SettingsProvider(mockPb);
  final vp = ViewProvider();

  return MultiProvider(
    providers: [
      ChangeNotifierProvider<ClipboardProvider>.value(value: cp),
      ChangeNotifierProvider<SettingsProvider>.value(value: sp),
      ChangeNotifierProvider<ViewProvider>.value(value: vp),
      // The General pane's launch-at-login toggle reads this provider.
      ChangeNotifierProvider<ShortcutService>.value(
          value: ShortcutService(ownsNativeRegistration: false)),
    ],
    child: MaterialApp(
      theme: theme,
      home: const Scaffold(body: SettingsWindowContent()),
    ),
  );
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
  });

  group('Maintenance Buttons - Headless Rendered Border & Theme Verification', () {
    testWidgets('Dark theme: Rendered Maintenance buttons inherit borderDark',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 1600));
      await tester.pumpWidget(_buildSettingsApp(theme: AppTheme.darkTheme));
      await tester.pumpAndSettle();

      // Navigate to History & Data pane where Maintenance buttons reside
      final historyTab = find.text('History & Data');
      expect(historyTab, findsOneWidget);
      await tester.tap(historyTab);
      await tester.pumpAndSettle();

      final exportFinder = find.widgetWithText(OutlinedButton, 'Export to JSON');
      final importFinder = find.widgetWithText(OutlinedButton, 'Import from JSON');
      final dedupFinder = find.widgetWithText(OutlinedButton, 'Remove Duplicates');

      expect(exportFinder, findsOneWidget);
      expect(importFinder, findsOneWidget);
      expect(dedupFinder, findsOneWidget);

      // Verify each rendered OutlinedButton resolves the theme side property
      for (final finder in [exportFinder, importFinder, dedupFinder]) {
        final btn = tester.widget<OutlinedButton>(finder);
        final theme = Theme.of(tester.element(finder));
        final effectiveStyle = btn.defaultStyleOf(tester.element(finder))
            .merge(theme.outlinedButtonTheme.style)
            .merge(btn.style);

        final side = effectiveStyle.side?.resolve({});
        expect(side, isNotNull);
        expect(side!.color, equals(AppTheme.borderDark));
        expect(side.width, equals(1.0));
      }
    });

    testWidgets('Light theme: Rendered Maintenance buttons inherit borderLight',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 1600));
      await tester.pumpWidget(_buildSettingsApp(theme: AppTheme.lightTheme));
      await tester.pumpAndSettle();

      // Navigate to History & Data pane where Maintenance buttons reside
      final historyTab = find.text('History & Data');
      expect(historyTab, findsOneWidget);
      await tester.tap(historyTab);
      await tester.pumpAndSettle();

      final exportFinder = find.widgetWithText(OutlinedButton, 'Export to JSON');
      final importFinder = find.widgetWithText(OutlinedButton, 'Import from JSON');
      final dedupFinder = find.widgetWithText(OutlinedButton, 'Remove Duplicates');

      expect(exportFinder, findsOneWidget);
      expect(importFinder, findsOneWidget);
      expect(dedupFinder, findsOneWidget);

      // Verify each rendered OutlinedButton resolves the theme side property
      for (final finder in [exportFinder, importFinder, dedupFinder]) {
        final btn = tester.widget<OutlinedButton>(finder);
        final theme = Theme.of(tester.element(finder));
        final effectiveStyle = btn.defaultStyleOf(tester.element(finder))
            .merge(theme.outlinedButtonTheme.style)
            .merge(btn.style);

        final side = effectiveStyle.side?.resolve({});
        expect(side, isNotNull);
        expect(side!.color, equals(AppTheme.borderLight));
        expect(side.width, equals(1.0));
      }
    });
  });
}
