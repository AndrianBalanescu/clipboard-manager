import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/dock_layout.dart';

enum ViewMode { list, grid }

class ViewProvider with ChangeNotifier {
  static const MethodChannel _syncChannel =
      MethodChannel('clipboard_app/shortcuts');
  static const String _prefsKeyViewMode = 'view_mode';
  static const String _prefsKeyGridColumns = 'grid_columns';
  static const String _prefsKeyCardHeight = 'card_height';
  static const String _prefsKeyPasteStackOrder = 'paste_stack_order';
  static const String _prefsKeyActiveWorkspace = 'active_workspace';
  static const String _prefsKeyIsPinned = 'is_pinned';
  static const String _prefsKeyShowUrlPreviews = 'show_url_previews';
  static const String _prefsKeyPrefetchUrlMetadata = 'prefetch_url_metadata';

  ViewMode _viewMode = ViewMode.grid; // Default to grid view
  int _gridColumns = 3;
  int _cardHeight = 100; // Grid card preview height in px (60..400)
  String _pasteStackOrder = 'fifo';
  String? _activeWorkspaceId; // NP6: active workspace for clipboard isolation
  bool _isPinned = false; // Keep window open on blur & copy
  bool _isFullScreen = false; // Full screen expanded dock mode
  bool _showUrlPreviews = true; // Show rich link preview cards
  bool _prefetchUrlMetadata = true; // Proactively fetch metadata on copy
  DockOrientation _dockOrientation = DockOrientation.bottom;

  /// Preference keys the user changed after construction.
  ///
  /// [_loadPreferences] runs asynchronously from the constructor, so a fast
  /// change (for example picking a panel position right after the window opens)
  /// could be silently reverted by the load finishing later with the older
  /// stored value. Once a key is modified locally the stored value must not win.
  final Set<String> _locallyModified = {};

  ViewMode get viewMode => _viewMode;
  int get gridColumns => _gridColumns;
  int get cardHeight => _cardHeight;
  String get pasteStackOrder => _pasteStackOrder; // 'fifo' or 'lifo'
  String? get activeWorkspaceId => _activeWorkspaceId;
  bool get isPinned => _isPinned;
  bool get isFullScreen => _isFullScreen;
  bool get showUrlPreviews => _showUrlPreviews;
  bool get prefetchUrlMetadata => _prefetchUrlMetadata;
  DockOrientation get dockOrientation => _dockOrientation;

  ViewProvider() {
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    final savedMode = prefs.getString(_prefsKeyViewMode);
    final savedColumns = prefs.getInt(_prefsKeyGridColumns);
    final savedCardHeight = prefs.getInt(_prefsKeyCardHeight);
    final savedPasteOrder = prefs.getString(_prefsKeyPasteStackOrder);

    if (savedMode != null && savedMode == 'grid') {
      if (!_locallyModified.contains(_prefsKeyViewMode)) {
        _viewMode = ViewMode.grid;
      }
    }
    // Always default to grid view if no preference or invalid preference

    if (savedColumns != null && savedColumns >= 2 && savedColumns <= 6) {
      if (!_locallyModified.contains(_prefsKeyGridColumns)) {
        _gridColumns = savedColumns;
      }
    }

    if (savedCardHeight != null &&
        savedCardHeight >= 60 &&
        savedCardHeight <= 400) {
      if (!_locallyModified.contains(_prefsKeyCardHeight)) {
        _cardHeight = savedCardHeight;
      }
    }

    if (savedPasteOrder != null &&
        (savedPasteOrder == 'fifo' || savedPasteOrder == 'lifo')) {
      if (!_locallyModified.contains(_prefsKeyPasteStackOrder)) {
        _pasteStackOrder = savedPasteOrder;
      }
    }

    final savedWorkspace = prefs.getString(_prefsKeyActiveWorkspace);
    if (savedWorkspace != null && savedWorkspace.isNotEmpty) {
      if (!_locallyModified.contains(_prefsKeyActiveWorkspace)) {
        _activeWorkspaceId = savedWorkspace;
      }
    }

    if (!_locallyModified.contains(_prefsKeyIsPinned)) {
      _isPinned = prefs.getBool(_prefsKeyIsPinned) ?? false;
    }
    if (!_locallyModified.contains(dockOrientationPrefsKey)) {
      _dockOrientation = dockOrientationFromName(
        prefs.getString(dockOrientationPrefsKey),
      );
    }
    if (!_locallyModified.contains(_prefsKeyShowUrlPreviews)) {
      _showUrlPreviews = prefs.getBool(_prefsKeyShowUrlPreviews) ?? true;
    }
    if (!_locallyModified.contains(_prefsKeyPrefetchUrlMetadata)) {
      _prefetchUrlMetadata =
          prefs.getBool(_prefsKeyPrefetchUrlMetadata) ?? true;
    }

    notifyListeners();
  }

  Future<void> _broadcastViewSync() async {
    try {
      await _syncChannel.invokeMethod('notifyViewSync', <String, dynamic>{
        _prefsKeyGridColumns: _gridColumns,
        _prefsKeyCardHeight: _cardHeight,
        _prefsKeyPasteStackOrder: _pasteStackOrder,
        _prefsKeyActiveWorkspace: _activeWorkspaceId,
        _prefsKeyIsPinned: _isPinned,
        _prefsKeyShowUrlPreviews: _showUrlPreviews,
        _prefsKeyPrefetchUrlMetadata: _prefetchUrlMetadata,
        dockOrientationPrefsKey: dockOrientationName(_dockOrientation),
      }).timeout(const Duration(milliseconds: 500));
    } catch (_) {
      // Ignored in unit tests or on platforms without the native bridge.
      // The timeout matters: in widget tests an unhandled platform channel
      // never replies, so an unguarded await here hangs the test forever.
    }
  }

  /// Applies a live Appearance / ViewProvider update broadcast from the
  /// Settings window's separate Flutter engine. Returns true if the dock
  /// orientation changed so the caller can reposition the native window.
  bool applyRemoteSync(Map<dynamic, dynamic> data) {
    bool changed = false;
    bool orientationChanged = false;

    final cols = data[_prefsKeyGridColumns];
    if (cols is int && cols >= 2 && cols <= 6 && cols != _gridColumns) {
      _gridColumns = cols;
      changed = true;
    }

    final cardHeight = data[_prefsKeyCardHeight];
    if (cardHeight is int &&
        cardHeight >= 60 &&
        cardHeight <= 400 &&
        cardHeight != _cardHeight) {
      _cardHeight = cardHeight;
      changed = true;
    }

    final order = data[_prefsKeyPasteStackOrder];
    if (order is String &&
        (order == 'fifo' || order == 'lifo') &&
        order != _pasteStackOrder) {
      _pasteStackOrder = order;
      changed = true;
    }

    if (data.containsKey(_prefsKeyActiveWorkspace)) {
      final ws = data[_prefsKeyActiveWorkspace] as String?;
      if (ws != _activeWorkspaceId) {
        _activeWorkspaceId = ws;
        changed = true;
      }
    }

    final pinned = data[_prefsKeyIsPinned];
    if (pinned is bool && pinned != _isPinned) {
      _isPinned = pinned;
      changed = true;
    }

    final showPreviews = data[_prefsKeyShowUrlPreviews];
    if (showPreviews is bool && showPreviews != _showUrlPreviews) {
      _showUrlPreviews = showPreviews;
      changed = true;
    }

    final prefetch = data[_prefsKeyPrefetchUrlMetadata];
    if (prefetch is bool && prefetch != _prefetchUrlMetadata) {
      _prefetchUrlMetadata = prefetch;
      changed = true;
    }

    final orientName = data[dockOrientationPrefsKey];
    if (orientName is String) {
      final orient = dockOrientationFromName(orientName);
      if (orient != _dockOrientation) {
        _dockOrientation = orient;
        changed = true;
        orientationChanged = true;
      }
    }

    if (changed) {
      notifyListeners();
    }
    return orientationChanged;
  }

  /// Re-reads persisted preferences from SharedPreferences (removing cached
  /// entries first so cross-engine writes are picked up).
  Future<bool> reloadFromDisk() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final prevOrientation = _dockOrientation;
      _locallyModified.clear();
      await _loadPreferences();
      return _dockOrientation != prevOrientation;
    } catch (_) {
      return false;
    }
  }

  Future<void> togglePin() async {
    _locallyModified.add(_prefsKeyIsPinned);
    _isPinned = !_isPinned;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefsKeyIsPinned, _isPinned);
    await _broadcastViewSync();
  }

  void toggleFullScreen() {
    _isFullScreen = !_isFullScreen;
    notifyListeners();
  }

  void setFullScreen(bool value) {
    if (_isFullScreen == value) return;
    _isFullScreen = value;
    notifyListeners();
  }

  Future<void> setPinned(bool pinned) async {
    if (_isPinned == pinned) return;
    _locallyModified.add(_prefsKeyIsPinned);
    _isPinned = pinned;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefsKeyIsPinned, _isPinned);
    await _broadcastViewSync();
  }

  Future<void> setDockOrientation(DockOrientation orientation) async {
    if (_dockOrientation == orientation) return;
    _locallyModified.add(dockOrientationPrefsKey);
    _dockOrientation = orientation;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      dockOrientationPrefsKey,
      dockOrientationName(orientation),
    );
    await _broadcastViewSync();
  }

  Future<void> setViewMode(ViewMode mode) async {
    if (_viewMode == mode) return;

    _locallyModified.add(_prefsKeyViewMode);
    _viewMode = mode;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _prefsKeyViewMode, mode == ViewMode.grid ? 'grid' : 'list');
    await _broadcastViewSync();
  }

  Future<void> setGridColumns(int columns) async {
    if (columns < 2 || columns > 6) return;
    if (_gridColumns == columns) return;

    _locallyModified.add(_prefsKeyGridColumns);
    _gridColumns = columns;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_prefsKeyGridColumns, columns);
    await _broadcastViewSync();
  }

  /// Card preview height in px (grid cards use it directly; list previews
  /// scale it ×3 so the previous 300px default stays the default).
  Future<void> setCardHeight(int height) async {
    if (height < 60 || height > 400) return;
    if (_cardHeight == height) return;

    _locallyModified.add(_prefsKeyCardHeight);
    _cardHeight = height;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_prefsKeyCardHeight, height);
    await _broadcastViewSync();
  }

  Future<void> setPasteStackOrder(String order) async {
    if (order != 'fifo' && order != 'lifo') return;
    if (_pasteStackOrder == order) return;

    _locallyModified.add(_prefsKeyPasteStackOrder);
    _pasteStackOrder = order;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKeyPasteStackOrder, order);
    await _broadcastViewSync();
  }

  /// NP6: Set the active workspace. When non-null, new clipboard items are
  /// auto-assigned to this group and the list filters to show only items in
  /// this workspace. Pass null to return to the default ungrouped view.
  Future<void> setActiveWorkspace(String? workspaceId) async {
    if (_activeWorkspaceId == workspaceId) return;
    _locallyModified.add(_prefsKeyActiveWorkspace);
    _activeWorkspaceId = workspaceId;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    if (workspaceId != null) {
      await prefs.setString(_prefsKeyActiveWorkspace, workspaceId);
    } else {
      await prefs.remove(_prefsKeyActiveWorkspace);
    }
    await _broadcastViewSync();
  }

  Future<void> setShowUrlPreviews(bool show) async {
    if (_showUrlPreviews == show) return;
    _locallyModified.add(_prefsKeyShowUrlPreviews);
    _showUrlPreviews = show;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefsKeyShowUrlPreviews, show);
    await _broadcastViewSync();
  }

  Future<void> setPrefetchUrlMetadata(bool prefetch) async {
    if (_prefetchUrlMetadata == prefetch) return;
    _locallyModified.add(_prefsKeyPrefetchUrlMetadata);
    _prefetchUrlMetadata = prefetch;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefsKeyPrefetchUrlMetadata, prefetch);
    await _broadcastViewSync();
  }

  int getResponsiveColumns(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    // The user's Grid Columns setting is an explicit choice — it must be
    // honored in EVERY mode, including full screen (previously full screen
    // passed cap: null, so the setting was silently ignored and the panel
    // always rendered the width-derived column count).
    return dockGridColumns(
      orientation: _dockOrientation,
      width: width,
      cap: _gridColumns > 0 ? _gridColumns : null,
      isFullScreen: _isFullScreen,
    );
  }

  ViewMode getResponsiveViewMode(BuildContext context) {
    // Always use grid view - no responsive switching to list
    return _viewMode;
  }
}
