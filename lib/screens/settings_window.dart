import 'dart:ui';

import 'package:desktop_multi_window/desktop_multi_window.dart';

/// Opens Settings as its own macOS window (real NSWindow, centered, large).
///
/// Uses desktop_multi_window: spawning gives a brand-new Flutter engine inside
/// a separate NSWindow. The new engine re-enters main() with args
/// ["multi_window", windowId, args]; main() routes that to
/// SettingsWindowContent which builds the Settings UI.
class SettingsWindow {
  static const Size _defaultSize = Size(920, 640);

  /// Open (or focus) the settings window from the main engine.
  static Future<void> open() async {
    try {
      final subWindows = await DesktopMultiWindow.getAllSubWindowIds();
      if (subWindows.isNotEmpty) {
        final controller = WindowController.fromWindowId(subWindows.first);
        await controller.show();
        return;
      }
    } catch (e) {
      print('⚠️ Failed to check existing subwindows: $e');
    }

    try {
      final controller = await DesktopMultiWindow.createWindow('settings');
      await controller.setTitle('Settings');
      await controller
          .setFrame(Rect.fromLTWH(0, 0, _defaultSize.width, _defaultSize.height));
      await controller.center();
      await controller.show();
    } catch (e) {
      print('❌ Failed to create settings window: $e');
    }
  }
}
