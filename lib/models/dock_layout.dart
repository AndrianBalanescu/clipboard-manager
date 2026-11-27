import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Where the clipboard panel docks on screen.
///
/// The panel is anchored to the primary display's *visible* frame, so it never
/// overlaps the menu bar or the Dock.
enum DockOrientation {
  /// Full-width panel flush with the bottom edge (the original layout).
  bottom,

  /// Vertical panel flush with the left edge.
  left,

  /// Vertical panel flush with the right edge.
  right,
}

/// SharedPreferences key for the persisted orientation.
const String dockOrientationPrefsKey = 'dock_orientation';

/// Bottom panel height: 15% taller than the original 360px dock, so a third
/// row of cards fits without scrolling.
const double kBottomDockHeight = 414.0;

/// Side panel width. Wide enough for a readable card preview, narrow enough to
/// leave the desktop usable next to it.
const double kSideDockWidth = 420.0;

/// Parses a persisted orientation name, falling back to [DockOrientation.bottom]
/// for missing or unknown values.
DockOrientation dockOrientationFromName(String? name) {
  switch (name) {
    case 'left':
      return DockOrientation.left;
    case 'right':
      return DockOrientation.right;
    case 'bottom':
    default:
      return DockOrientation.bottom;
  }
}

/// The value persisted for [orientation].
String dockOrientationName(DockOrientation orientation) => orientation.name;

/// Reads the persisted orientation.
///
/// Called from the bootstrap path before any provider exists, and again from
/// [ViewProvider], so the window geometry and the in-app layout never disagree.
Future<DockOrientation> loadDockOrientation() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return dockOrientationFromName(prefs.getString(dockOrientationPrefsKey));
  } catch (_) {
    return DockOrientation.bottom;
  }
}

/// Screen-space bounds for the dock inside [visibleFrame] (the primary
/// display's visible area, in points, top-left origin).
///
/// When [isFullScreen] is true, the bounds expand to cover the entire [visibleFrame].
Rect dockBounds({
  required DockOrientation orientation,
  required Rect visibleFrame,
  bool isFullScreen = false,
}) {
  if (isFullScreen) {
    return visibleFrame;
  }
  switch (orientation) {
    case DockOrientation.bottom:
      final height = math.min(kBottomDockHeight, visibleFrame.height);
      return Rect.fromLTWH(
        visibleFrame.left,
        visibleFrame.bottom - height,
        visibleFrame.width,
        height,
      );
    case DockOrientation.left:
      final width = math.min(kSideDockWidth, visibleFrame.width);
      return Rect.fromLTWH(
        visibleFrame.left,
        visibleFrame.top,
        width,
        visibleFrame.height,
      );
    case DockOrientation.right:
      final width = math.min(kSideDockWidth, visibleFrame.width);
      return Rect.fromLTWH(
        visibleFrame.right - width,
        visibleFrame.top,
        width,
        visibleFrame.height,
      );
  }
}

/// Column count for the card grid at [width] inside the panel.
///
/// A vertical side dock is far narrower than the bottom dock, so it collapses to
/// a single column below [sideDockSingleColumnWidth] instead of squeezing two
/// unreadable cards side by side. [cap] comes from the user's Grid Columns
/// setting and only ever reduces the computed count.
int dockGridColumns({
  required DockOrientation orientation,
  required double width,
  int? cap,
  bool isFullScreen = false,
}) {
  int columns;
  if (isFullScreen || orientation == DockOrientation.bottom) {
    if (width < 600) {
      columns = 2;
    } else if (width < 900) {
      columns = 3;
    } else if (width < 1200) {
      columns = 4;
    } else if (width < 1600) {
      columns = 5;
    } else {
      columns = (width / 280).floor().clamp(5, 8);
    }
  } else if (width < sideDockSingleColumnWidth) {
    columns = 1;
  } else if (width < 900) {
    columns = 2;
  } else {
    columns = 3;
  }

  if (cap != null && cap > 0 && columns > cap) {
    columns = cap;
  }
  return columns;
}

/// Below this panel width a vertical dock cannot fit two readable cards.
const double sideDockSingleColumnWidth = 560.0;

/// Whether [orientation] renders as a vertical side panel.
bool isVerticalDock(DockOrientation orientation) =>
    orientation != DockOrientation.bottom;
