import 'dart:ui';

import 'package:clipboard_manager/models/dock_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const visibleFrame = Rect.fromLTWH(0, 25, 1728, 1050);

  group('dock bounds', () {
    test('bottom dock is flush with the visible bottom edge and 15% taller',
        () {
      final bounds = dockBounds(
        orientation: DockOrientation.bottom,
        visibleFrame: visibleFrame,
      );

      expect(bounds.height, kBottomDockHeight);
      expect(bounds.height, closeTo(360 * 1.15, 0.001));
      expect(bounds.width, visibleFrame.width);
      expect(bounds.bottom, visibleFrame.bottom);
    });

    test('left dock spans full visible height at the left edge', () {
      final bounds = dockBounds(
        orientation: DockOrientation.left,
        visibleFrame: visibleFrame,
      );

      expect(bounds.left, visibleFrame.left);
      expect(bounds.top, visibleFrame.top);
      expect(bounds.height, visibleFrame.height);
      expect(bounds.width, kSideDockWidth);
    });

    test('right dock spans full visible height at the right edge', () {
      final bounds = dockBounds(
        orientation: DockOrientation.right,
        visibleFrame: visibleFrame,
      );

      expect(bounds.right, visibleFrame.right);
      expect(bounds.top, visibleFrame.top);
      expect(bounds.height, visibleFrame.height);
      expect(bounds.width, kSideDockWidth);
    });

    test('never exceed a tiny visible frame', () {
      const tiny = Rect.fromLTWH(0, 25, 300, 200);
      final bottom = dockBounds(
        orientation: DockOrientation.bottom,
        visibleFrame: tiny,
      );
      final side = dockBounds(
        orientation: DockOrientation.right,
        visibleFrame: tiny,
      );

      expect(bottom.height, lessThanOrEqualTo(tiny.height));
      expect(side.width, lessThanOrEqualTo(tiny.width));
    });

    test('isFullScreen expands to the full visibleFrame regardless of orientation', () {
      final bounds = dockBounds(
        orientation: DockOrientation.bottom,
        visibleFrame: visibleFrame,
        isFullScreen: true,
      );
      expect(bounds, visibleFrame);

      final leftBounds = dockBounds(
        orientation: DockOrientation.left,
        visibleFrame: visibleFrame,
        isFullScreen: true,
      );
      expect(leftBounds, visibleFrame);
    });
  });

  group('grid columns per orientation', () {
    test('side dock stays at one column when narrow', () {
      expect(
        dockGridColumns(orientation: DockOrientation.left, width: 420),
        1,
      );
    });

    test('side dock allows two columns only when wide enough', () {
      expect(
        dockGridColumns(orientation: DockOrientation.right, width: 640),
        2,
      );
    });

    test('bottom dock keeps its wide-screen column counts', () {
      expect(
        dockGridColumns(orientation: DockOrientation.bottom, width: 1728),
        greaterThanOrEqualTo(5),
      );
    });

    test('grid column cap only reduces the computed count', () {
      expect(
        dockGridColumns(
          orientation: DockOrientation.bottom,
          width: 1728,
          cap: 3,
        ),
        3,
      );
      expect(
        dockGridColumns(
          orientation: DockOrientation.bottom,
          width: 640,
          cap: 6,
        ),
        3,
      );
    });
  });

  group('orientation persistence', () {
    test('round trips every orientation name', () {
      for (final orientation in DockOrientation.values) {
        expect(
          dockOrientationFromName(dockOrientationName(orientation)),
          orientation,
        );
      }
    });

    test('unknown or missing values fall back to bottom', () {
      expect(dockOrientationFromName(null), DockOrientation.bottom);
      expect(dockOrientationFromName('diagonal'), DockOrientation.bottom);
    });

    test('only non-bottom orientations are vertical', () {
      expect(isVerticalDock(DockOrientation.bottom), isFalse);
      expect(isVerticalDock(DockOrientation.left), isTrue);
      expect(isVerticalDock(DockOrientation.right), isTrue);
    });
  });
}
