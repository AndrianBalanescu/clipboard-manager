import 'package:clipboard_manager/models/dock_layout.dart';
import 'package:clipboard_manager/providers/view_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The panel position is chosen in the Settings window, which runs in its own
/// Flutter engine, and applied by the main window engine. The only channel
/// between them is SharedPreferences, so that contract is what these tests pin.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a Settings-side write is visible to a fresh main-engine read',
      () async {
    // Engine A: the Settings window persists the user's choice.
    final settingsEngineView = ViewProvider();
    await settingsEngineView.setDockOrientation(DockOrientation.right);

    // Engine B: the main window boots and reads the shared store.
    final mainEngineOrientation = await loadDockOrientation();
    expect(mainEngineOrientation, DockOrientation.right);
    expect(
      dockBounds(
        orientation: mainEngineOrientation,
        visibleFrame: const Rect.fromLTWH(0, 25, 1728, 1050),
      ).width,
      kSideDockWidth,
    );
  });

  test('a fresh ViewProvider picks up the persisted orientation', () async {
    SharedPreferences.setMockInitialValues({
      dockOrientationPrefsKey: 'left',
    });

    final provider = ViewProvider();
    // _loadPreferences is async; let it settle.
    await Future<void>.delayed(Duration.zero);

    expect(provider.dockOrientation, DockOrientation.left);
  });

  test('missing or corrupt stored values fall back to the bottom dock',
      () async {
    expect(await loadDockOrientation(), DockOrientation.bottom);

    SharedPreferences.setMockInitialValues({
      dockOrientationPrefsKey: 'sideways',
    });
    expect(await loadDockOrientation(), DockOrientation.bottom);
  });

  test('switching orientation updates the resolved panel geometry', () async {
    final provider = ViewProvider();
    const frame = Rect.fromLTWH(0, 25, 1728, 1050);

    await provider.setDockOrientation(DockOrientation.bottom);
    final bottom = dockBounds(
      orientation: provider.dockOrientation,
      visibleFrame: frame,
    );
    expect(bottom.width, frame.width);
    expect(bottom.height, kBottomDockHeight);

    await provider.setDockOrientation(DockOrientation.right);
    final right = dockBounds(
      orientation: provider.dockOrientation,
      visibleFrame: frame,
    );
    expect(right.width, kSideDockWidth);
    expect(right.height, frame.height);
    expect(right.right, frame.right);
  });

  test('grid columns follow the orientation the Settings window chose',
      () async {
    final provider = ViewProvider();
    await provider.setDockOrientation(DockOrientation.right);

    // Side dock width -> a single readable column, never the wide-dock count.
    final columns = dockGridColumns(
      orientation: provider.dockOrientation,
      width: kSideDockWidth,
      cap: provider.gridColumns,
    );
    expect(columns, 1);
  });

  test('applyRemoteSync propagates live Settings changes across engines', () async {
    final mainEngineView = ViewProvider();
    expect(mainEngineView.gridColumns, 3);
    expect(mainEngineView.dockOrientation, DockOrientation.bottom);
    expect(mainEngineView.isPinned, isFalse);
    expect(mainEngineView.showUrlPreviews, isTrue);

    final orientationChanged = mainEngineView.applyRemoteSync({
      'grid_columns': 5,
      'is_pinned': true,
      'show_url_previews': false,
      'paste_stack_order': 'lifo',
      dockOrientationPrefsKey: 'right',
    });

    expect(orientationChanged, isTrue);
    expect(mainEngineView.gridColumns, 5);
    expect(mainEngineView.isPinned, isTrue);
    expect(mainEngineView.showUrlPreviews, isFalse);
    expect(mainEngineView.pasteStackOrder, 'lifo');
    expect(mainEngineView.dockOrientation, DockOrientation.right);
  });
}
