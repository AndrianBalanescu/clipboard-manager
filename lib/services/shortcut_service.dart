import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Global keyboard bindings for Clipboard Manager.
///
/// The user records their own chord. Two independent bindings exist:
///   * toggle: modifier(s) + any supported key (default Option+V)
///   * quick paste: modifier(s) + 1…9 (default Option+1…9)
///
/// macOS has no public registry of other apps' shortcuts, so the only
/// authoritative availability check is attempting Carbon `RegisterEventHotKey`.
/// We probe the toggle chord once before registering; a failure is reported as
/// a collision so the UI can ask for another combination.
class ShortcutService extends ChangeNotifier {
  ShortcutService({this.ownsNativeRegistration = true});

  static const MethodChannel _channel =
      MethodChannel('clipboard_app/shortcuts');

  static const String _toggleKeyPreference = 'clipboard_shortcut_toggle_key';
  static const String _toggleModsPreference = 'clipboard_shortcut_toggle_mods';
  static const String _quickModsPreference = 'clipboard_shortcut_quick_mods';
  static const String _activeProfilePreference =
      'clipboard_shortcut_active_profile';
  static const String _statusPreference = 'clipboard_shortcut_status';

  /// Defaults: Option + V opens the panel, Option + 1…9 quick-pastes.
  static const int defaultKeyId = 0x76; // LogicalKeyboardKey.keyV
  static const List<HotKeyModifier> defaultModifiers = [HotKeyModifier.alt];

  final List<HotKey> _registeredHotKeys = [];
  bool _initialized = false;
  bool _nativeEventHandlerInstalled = false;
  bool _nativeShortcutsRegistered = false;
  bool _remoteActive = false;

  /// The main window drives the single native Carbon registration; the Settings
  /// multi-window engine observes and requests changes.
  final bool ownsNativeRegistration;

  int _toggleKeyId = defaultKeyId;
  List<HotKeyModifier> _toggleModifiers = List.of(defaultModifiers);
  List<HotKeyModifier> _quickModifiers = List.of(defaultModifiers);
  String _statusMessage = 'Checking shortcut availability…';
  final List<String> _collisions = [];

  VoidCallback? onToggleApp;
  void Function(int index)? onQuickPaste;
  VoidCallback? onOpenSettings;
  void Function(Map<dynamic, dynamic> payload)? onViewSyncChanged;

  int get toggleKeyId => _toggleKeyId;
  LogicalKeyboardKey get toggleKey => LogicalKeyboardKey(_toggleKeyId);
  List<HotKeyModifier> get toggleModifiers =>
      List.unmodifiable(_toggleModifiers);
  List<HotKeyModifier> get quickModifiers => List.unmodifiable(_quickModifiers);
  String get statusMessage => _statusMessage;
  List<String> get collisions => List.unmodifiable(_collisions);
  bool get isObserving => !ownsNativeRegistration;
  bool get hasActiveShortcuts =>
      _registeredHotKeys.isNotEmpty || _nativeShortcutsRegistered;
  bool get shortcutsActive =>
      ownsNativeRegistration ? hasActiveShortcuts : _remoteActive;

  String get toggleShortcutLabel =>
      '${modifierLabel(_toggleModifiers)} + ${keyLabel(toggleKey)}';
  String get quickPasteShortcutLabel =>
      '${modifierLabel(_quickModifiers)} + 1–9';
  String get displayStatusMessage => _statusMessage;

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      await _installNativeEventHandler();
    }
    final preferences = await SharedPreferences.getInstance();
    _toggleKeyId = preferences.getInt(_toggleKeyPreference) ?? defaultKeyId;
    _toggleModifiers = _decodeModifiers(
            preferences.getStringList(_toggleModsPreference)) ??
        List.of(defaultModifiers);
    _quickModifiers = _decodeModifiers(
            preferences.getStringList(_quickModsPreference)) ??
        List.of(defaultModifiers);

    if (ownsNativeRegistration) {
      await applyBindings(persist: false);
    } else {
      // Observer engine: reflect the owner's broadcast state.
      _remoteActive =
          preferences.getBool('${_activeProfilePreference}_active') ?? false;
      _statusMessage = preferences.getString(_statusPreference) ??
          'Managed by the main window.';
      notifyListeners();
    }
  }

  Future<void> _installNativeEventHandler() async {
    if (_nativeEventHandlerInstalled) return;
    _nativeEventHandlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'openSettings':
          onOpenSettings?.call();
          return null;
        case 'toggleApp':
          onToggleApp?.call();
          return null;
        case 'viewSyncChanged':
          final args = call.arguments;
          if (args is Map) onViewSyncChanged?.call(args);
          return null;
        case 'shortcutStateChanged':
          final args = call.arguments;
          if (args is Map) {
            _remoteActive = args['active'] == true;
            final status = args['statusMessage'];
            if (status is String && status.isNotEmpty) _statusMessage = status;
            final keyId = args['toggleKeyId'];
            if (keyId is num) _toggleKeyId = keyId.toInt();
            final toggleMods = _decodeModifiers(
                (args['toggleMods'] as List?)?.cast<String>());
            if (toggleMods != null) _toggleModifiers = toggleMods;
            final quickMods = _decodeModifiers(
                (args['quickMods'] as List?)?.cast<String>());
            if (quickMods != null) _quickModifiers = quickMods;
            notifyListeners();
          }
          return null;
        case 'shortcutBindingRequested':
          if (ownsNativeRegistration) {
            final args = call.arguments;
            if (args is Map) {
              await updateBindings(
                toggleKeyId: (args['toggleKeyId'] as num?)?.toInt(),
                toggleModifiers: _decodeModifiers(
                    (args['toggleMods'] as List?)?.cast<String>()),
                quickModifiers: _decodeModifiers(
                    (args['quickMods'] as List?)?.cast<String>()),
              );
            }
          }
          return null;
        case 'shortcutPressed':
          final arguments = call.arguments;
          if (arguments is! Map) return null;
          final id = arguments['id'];
          if (id is! num) return null;
          final shortcutId = id.toInt();
          if (shortcutId == 1) {
            onToggleApp?.call();
          } else if (shortcutId >= 2 && shortcutId <= 10) {
            onQuickPaste?.call(shortcutId - 1);
          }
          return null;
      }
      return null;
    });
  }

  /// Change one or more bindings. On the owner engine this re-registers
  /// immediately; on the observer it persists and asks the owner to apply.
  Future<void> updateBindings({
    int? toggleKeyId,
    List<HotKeyModifier>? toggleModifiers,
    List<HotKeyModifier>? quickModifiers,
  }) async {
    if (toggleKeyId != null) _toggleKeyId = toggleKeyId;
    if (toggleModifiers != null) _toggleModifiers = List.of(toggleModifiers);
    if (quickModifiers != null) _quickModifiers = List.of(quickModifiers);
    await _persistBindings();

    if (ownsNativeRegistration) {
      await applyBindings();
    } else {
      notifyListeners();
      if (defaultTargetPlatform == TargetPlatform.macOS) {
        try {
          await _channel.invokeMethod<dynamic>(
            'broadcastShortcutBindingRequest',
            _bindingPayload(),
          );
        } catch (error) {
          debugPrint('⚠️ Could not broadcast binding request: $error');
        }
      }
    }
  }

  Future<void> resetToDefaults() => updateBindings(
        toggleKeyId: defaultKeyId,
        toggleModifiers: List.of(defaultModifiers),
        quickModifiers: List.of(defaultModifiers),
      );

  Future<void> applyBindings({bool persist = true}) async {
    _collisions.clear();
    _statusMessage = 'Activating $toggleShortcutLabel…';
    notifyListeners();

    await _unregisterCurrent();

    if (!_hasModifier(_toggleModifiers) || !_hasModifier(_quickModifiers)) {
      _statusMessage = 'A shortcut needs at least one modifier key.';
      _collisions.add(_statusMessage);
      await _publishState(persist);
      return;
    }

    if (!await _isToggleAvailable()) {
      _statusMessage =
          '$toggleShortcutLabel is already taken by macOS or another app.';
      _collisions.add(_statusMessage);
      await _publishState(persist);
      return;
    }

    try {
      await _registerBindings();
      _statusMessage = 'Active · $toggleShortcutLabel';
    } catch (error) {
      _statusMessage = 'Could not register $toggleShortcutLabel: $error';
      _collisions.add(_statusMessage);
      await _unregisterCurrent();
    }
    await _publishState(persist);
  }

  Future<void> _publishState(bool persist) async {
    if (persist) await _persistBindings();
    notifyListeners();
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(_statusPreference, _statusMessage);
      await preferences.setBool(
          '${_activeProfilePreference}_active', hasActiveShortcuts);
    } catch (_) {}
    if (!ownsNativeRegistration ||
        defaultTargetPlatform != TargetPlatform.macOS) {
      return;
    }
    try {
      await _channel.invokeMethod<dynamic>(
        'broadcastShortcutState',
        <String, dynamic>{
          ..._bindingPayload(),
          'statusMessage': _statusMessage,
          'active': hasActiveShortcuts,
        },
      );
    } catch (error) {
      debugPrint('⚠️ Could not broadcast shortcut state: $error');
    }
  }

  Map<String, dynamic> _bindingPayload() => <String, dynamic>{
        'toggleKeyId': _toggleKeyId,
        'toggleMods': _encodeModifiers(_toggleModifiers),
        'quickMods': _encodeModifiers(_quickModifiers),
      };

  Future<void> _persistBindings() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setInt(_toggleKeyPreference, _toggleKeyId);
    await preferences.setStringList(
        _toggleModsPreference, _encodeModifiers(_toggleModifiers));
    await preferences.setStringList(
        _quickModsPreference, _encodeModifiers(_quickModifiers));
  }

  Future<void> _registerBindings() async {
    const digitKeys = [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit6,
      LogicalKeyboardKey.digit7,
      LogicalKeyboardKey.digit8,
      LogicalKeyboardKey.digit9,
    ];

    if (defaultTargetPlatform == TargetPlatform.macOS) {
      final shortcuts = <Map<String, dynamic>>[
        {
          'id': 1,
          'keyCode': _macOSKeyCode(toggleKey),
          'modifiers': _nativeModifierNames(_toggleModifiers),
        },
        for (int index = 0; index < digitKeys.length; index++)
          {
            'id': index + 2,
            'keyCode': _macOSKeyCode(digitKeys[index]),
            'modifiers': _nativeModifierNames(_quickModifiers),
          },
      ];
      final response = await _channel.invokeMethod<dynamic>(
        'registerShortcuts',
        <String, dynamic>{'shortcuts': shortcuts},
      );
      final registered = response is Map && response['registered'] == true;
      if (!registered) {
        throw StateError(
            'Native registration failed (status: ${response is Map ? response['status'] : 'unknown'})');
      }
      _nativeShortcutsRegistered = true;
      return;
    }

    final toggleHotKey = HotKey(
      key: toggleKey,
      modifiers: _toggleModifiers,
      scope: HotKeyScope.system,
    );
    await hotKeyManager.register(
      toggleHotKey,
      keyDownHandler: (_) => onToggleApp?.call(),
    );
    _registeredHotKeys.add(toggleHotKey);

    for (int index = 0; index < digitKeys.length; index++) {
      final pasteKey = HotKey(
        key: digitKeys[index],
        modifiers: _quickModifiers,
        scope: HotKeyScope.system,
      );
      await hotKeyManager.register(
        pasteKey,
        keyDownHandler: (_) => onQuickPaste?.call(index + 1),
      );
      _registeredHotKeys.add(pasteKey);
    }
  }

  Future<void> _unregisterCurrent() async {
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      if (!_nativeShortcutsRegistered) return;
      await _channel.invokeMethod<void>('unregisterShortcuts');
      _nativeShortcutsRegistered = false;
      return;
    }
    if (_registeredHotKeys.isNotEmpty) {
      await hotKeyManager.unregisterAll();
      _registeredHotKeys.clear();
    }
  }

  /// One probe of the toggle chord. Advisory; registration remains the
  /// authoritative check. Non-macOS has no probe and falls through to register.
  Future<bool> _isToggleAvailable() async {
    if (defaultTargetPlatform != TargetPlatform.macOS) return true;
    try {
      final result = await _channel.invokeMethod<dynamic>(
        'checkAvailability',
        <String, dynamic>{
          'shortcuts': [
            {
              'id': 0,
              'keyCode': _macOSKeyCode(toggleKey),
              'modifiers': _nativeModifierNames(_toggleModifiers),
            },
          ],
        },
      );
      if (result is Map && result['results'] is List) {
        final results =
            (result['results'] as List).whereType<Map>().toList(growable: false);
        if (results.isNotEmpty) return results.first['available'] == true;
      }
      return true;
    } catch (error) {
      debugPrint('⚠️ Cannot probe shortcut availability: $error');
      return true;
    }
  }

  static bool _hasModifier(List<HotKeyModifier> modifiers) =>
      modifiers.any((m) => m != HotKeyModifier.fn && m != HotKeyModifier.capsLock);

  static List<String> _encodeModifiers(List<HotKeyModifier> modifiers) =>
      modifiers.map((m) => m.name).toList();

  static List<HotKeyModifier>? _decodeModifiers(List<String>? names) {
    if (names == null || names.isEmpty) return null;
    final result = <HotKeyModifier>[];
    for (final name in names) {
      for (final modifier in HotKeyModifier.values) {
        if (modifier.name == name) result.add(modifier);
      }
    }
    return result.isEmpty ? null : result;
  }

  static String modifierLabel(List<HotKeyModifier> modifiers) {
    const labels = <HotKeyModifier, String>{
      HotKeyModifier.meta: 'Command',
      HotKeyModifier.control: 'Control',
      HotKeyModifier.alt: 'Option',
      HotKeyModifier.shift: 'Shift',
      HotKeyModifier.fn: 'Fn',
      HotKeyModifier.capsLock: 'Caps Lock',
    };
    const order = [
      HotKeyModifier.meta,
      HotKeyModifier.control,
      HotKeyModifier.shift,
      HotKeyModifier.alt,
      HotKeyModifier.fn,
      HotKeyModifier.capsLock,
    ];
    return order
        .where(modifiers.contains)
        .map((modifier) => labels[modifier]!)
        .join(' + ');
  }

  static String keyLabel(LogicalKeyboardKey key) =>
      key.keyLabel.isEmpty ? (key.debugName ?? 'key') : key.keyLabel;

  /// Keys the recorder accepts (letters, digits, space, return, tab, escape)
  /// and their Carbon virtual key codes.
  static const Map<int, int> supportedMacKeys = {
    0x61: 0x00, // A
    0x62: 0x0B, // B
    0x63: 0x08, // C
    0x64: 0x02, // D
    0x65: 0x0E, // E
    0x66: 0x03, // F
    0x67: 0x05, // G
    0x68: 0x04, // H
    0x69: 0x22, // I
    0x6A: 0x26, // J
    0x6B: 0x28, // K
    0x6C: 0x25, // L
    0x6D: 0x2E, // M
    0x6E: 0x2D, // N
    0x6F: 0x1F, // O
    0x70: 0x23, // P
    0x71: 0x0C, // Q
    0x72: 0x0F, // R
    0x73: 0x01, // S
    0x74: 0x11, // T
    0x75: 0x20, // U
    0x76: 0x09, // V
    0x77: 0x0D, // W
    0x78: 0x07, // X
    0x79: 0x10, // Y
    0x7A: 0x06, // Z
    0x30: 0x1D, // 0
    0x31: 0x12, // 1
    0x32: 0x13, // 2
    0x33: 0x14, // 3
    0x34: 0x15, // 4
    0x35: 0x17, // 5
    0x36: 0x16, // 6
    0x37: 0x1A, // 7
    0x38: 0x1C, // 8
    0x39: 0x19, // 9
    0x20: 0x31, // Space
    0x0D: 0x24, // Return
    0x09: 0x30, // Tab
    0x1B: 0x35, // Escape
  };

  static bool supportsKey(LogicalKeyboardKey key) =>
      supportedMacKeys.containsKey(key.keyId);

  int _macOSKeyCode(LogicalKeyboardKey key) {
    final code = supportedMacKeys[key.keyId];
    if (code == null) {
      throw ArgumentError.value(key, 'key', 'Unsupported shortcut key');
    }
    return code;
  }

  List<String> _nativeModifierNames(List<HotKeyModifier> modifiers) {
    return modifiers.map((modifier) {
      switch (modifier) {
        case HotKeyModifier.meta:
          return 'meta';
        case HotKeyModifier.control:
          return 'control';
        case HotKeyModifier.alt:
          return 'alt';
        case HotKeyModifier.shift:
          return 'shift';
        case HotKeyModifier.fn:
          return 'fn';
        case HotKeyModifier.capsLock:
          return 'capsLock';
      }
    }).toList();
  }

  /// Posts ⌘V to the frontmost application so global quick paste actually
  /// pastes instead of only filling the clipboard. Returns false when macOS
  /// Accessibility trust is missing (the user is prompted once).
  Future<bool> pasteIntoFrontmostApp() async {
    if (defaultTargetPlatform != TargetPlatform.macOS) return false;
    try {
      return await _channel.invokeMethod('pasteClipboard') == true;
    } catch (error) {
      debugPrint('⚠️ Could not paste into frontmost app: $error');
      return false;
    }
  }

  /// Launch at Login (native).
  Future<bool> getLaunchAtLogin() async {
    if (defaultTargetPlatform != TargetPlatform.macOS) return false;
    try {
      return await _channel.invokeMethod('getLaunchAtLogin') == true;
    } catch (e) {
      debugPrint('⚠️ Failed to query launch at login: $e');
      return false;
    }
  }

  Future<bool> setLaunchAtLogin(bool enable) async {
    if (defaultTargetPlatform != TargetPlatform.macOS) return false;
    try {
      return await _channel
              .invokeMethod('setLaunchAtLogin', {'enable': enable}) ==
          true;
    } catch (e) {
      debugPrint('⚠️ Failed to set launch at login: $e');
      return false;
    }
  }

  @override
  Future<void> dispose() async {
    await _unregisterCurrent();
    _nativeEventHandlerInstalled = false;
    _initialized = false;
    super.dispose();
  }
}
