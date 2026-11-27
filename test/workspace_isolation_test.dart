import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:clipboard_manager/providers/view_provider.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('NP6: Workspace isolation', () {
    test('activeWorkspaceId is null by default', () {
      final vp = ViewProvider();
      expect(vp.activeWorkspaceId, isNull);
    });

    test('setActiveWorkspace updates activeWorkspaceId', () async {
      final vp = ViewProvider();
      await vp.setActiveWorkspace('group-123');
      expect(vp.activeWorkspaceId, 'group-123');
    });

    test('setActiveWorkspace(null) clears the workspace', () async {
      final vp = ViewProvider();
      await vp.setActiveWorkspace('group-123');
      expect(vp.activeWorkspaceId, 'group-123');

      await vp.setActiveWorkspace(null);
      expect(vp.activeWorkspaceId, isNull);
    });

    test('setActiveWorkspace persists across instances', () async {
      final vp1 = ViewProvider();
      await vp1.setActiveWorkspace('ws-persist-test');

      // Create a new instance — it should load the persisted value
      final vp2 = ViewProvider();
      // Give the async _loadPreferences a tick to complete
      await Future.delayed(const Duration(milliseconds: 100));
      expect(vp2.activeWorkspaceId, 'ws-persist-test');
    });

    test('setActiveWorkspace notifies listeners', () async {
      final vp = ViewProvider();
      var notifyCount = 0;
      vp.addListener(() => notifyCount++);

      await vp.setActiveWorkspace('group-notify');
      expect(notifyCount, greaterThan(0));
    });

    test('setActiveWorkspace is idempotent — same value does not notify',
        () async {
      final vp = ViewProvider();
      await Future.delayed(const Duration(milliseconds: 100));
      await vp.setActiveWorkspace('group-same');
      var notifyCount = 0;
      vp.addListener(() => notifyCount++);

      await vp.setActiveWorkspace('group-same');
      expect(notifyCount, 0);
    });
  });
}