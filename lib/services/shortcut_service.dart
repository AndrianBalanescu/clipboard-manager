import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Global system-wide keyboard shortcuts for Clipboard Manager.
///
/// macOS cannot tell us which app owns a shortcut, but its Carbon API can tell
/// us whether a combination is currently registerable. We reserve/check every
/// key in a profile before registering it and automatically fall back when a
/// system setting or another app already owns part of a profile.
class ShortcutService extends ChangeNotifier {
  ShortcutService({this.ownsNativeRegistration = true});

  static const MethodChannel _availabilityChannel =
      MethodChannel('clipboard_app/shortcuts');
  static const String _profilePreference = 'clipboard_shortcut_profile';

  static const List<ShortcutProfile> profiles = [
    ShortcutProfile(
      id: 'auto',
      label: 'Automatic (recommended)',
      modifiers: [HotKeyModifier.alt],
    ),
    ShortcutProfile(
      id: 'option',
      label: 'Option',
      modifiers: [HotKeyModifier.alt],
    ),
    ShortcutProfile(
      id: 'shift_option',
      label: 'Shift + Option',
      modifiers: [HotKeyModifier.shift, HotKeyModifier.alt],
    ),
    ShortcutProfile(
      id: 'command_control_option',
      label: 'Command + Control + Option',
      modifiers: [
        HotKeyModifier.meta,
        HotKeyModifier.control,
        HotKeyModifier.alt,
      ],
    ),
    ShortcutProfile(
      id: 'control_shift_option',
      label: 'Control + Shift + Option',
      modifiers: [
        HotKeyModifier.control,
        HotKeyModifier.shift,
        HotKeyModifier.alt,
      ],
    ),
    ShortcutProfile(
      id: 'command_option',
      label: 'Command + Option',
      modifiers: [HotKeyModifier.meta, HotKeyModifier.alt],
    ),
  ];

  final List<HotKey> _registeredHotKeys = [];
  bool _initialized = false;
  bool _nativeEventHandlerInstalled = false;
  bool _nativeShortcutsRegistered = false;
  /// Whether this engine isolate may drive the single native Carbon
  /// registration. The main window owns it by default; the settings
  /// multi-window engine is constructed with `false` so it never re-registers
  /// over the main engine's hot keys (Carbon replaces on collision, and the
  /// profile fallback ladder could land on different modifiers).
  final bool ownsNativeRegistration;
  String _configuredProfileId = 'auto';
  String _activeProfileId = '';
  String _statusMessage = 'Checking shortcut availability…';
  final List<String> _collisions = [];

  VoidCallback? onToggleApp;
  void Function(int index)? onQuickPaste;
  VoidCallback? onOpenSettings;
  void Function(Map<dynamic, dynamic> payload)? onViewSyncChanged;

  String get configuredProfileId => _configuredProfileId;
  String get activeProfileId => _activeProfileId;
  String get statusMessage => _statusMessage;
  List<String> get collisions => List.unmodifiable(_collisions);
  bool get hasActiveShortcuts =>
      _registeredHotKeys.isNotEmpty || _nativeShortcutsRegistered;

  String get toggleShortcutLabel {
    final profile = _profileById(_activeProfileId);
    return profile == null ? 'Unavailable' : '${profile.modifierLabel} + V';
  }

  String get quickPasteShortcutLabel {
    final profile = _profileById(_activeProfileId);
    return profile == null ? 'Unavailable' : '${profile.modifierLabel} + 1–9';
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      await _installNativeEventHandler();
    }
    final preferences = await SharedPreferences.getInstance();
    _configuredProfileId = preferences.getString(_profilePreference) ?? 'auto';
    if (ownsNativeRegistration) {
      await applyProfile(_configuredProfileId, persist: false);
    } else {
      // Observer engine (settings window): reflect state only, never touch the
      // single native Carbon registration owned by the main window.
      _activeProfileId = '';
      _statusMessage = 'Managed by the main window.';
    }
  }

  /// Apply a profile chosen from a settings-window engine. When this engine
  /// owns the native registration it applies immediately; otherwise it only
  /// persists the choice so the main engine picks it up on next launch.
  Future<void> requestProfile(String profileId) async {
    if (ownsNativeRegistration) {
      await applyProfile(profileId);
    } else {
      _configuredProfileId = profileId;
      await _persistProfile();
      notifyListeners();
    }
  }

  Future<void> _installNativeEventHandler() async {
    if (_nativeEventHandlerInstalled) return;
    _nativeEventHandlerInstalled = true;
    _availabilityChannel.setMethodCallHandler((call) async {
      if (call.method == 'openSettings') {
        debugPrint('🔑 Shortcut: open settings (⌘, from native menu)');
        onOpenSettings?.call();
        return null;
      }
      if (call.method == 'toggleApp') {
        debugPrint('🔑 Native request: toggle window');
        onToggleApp?.call();
        return null;
      }
      if (call.method == 'viewSyncChanged') {
        final args = call.arguments;
        if (args is Map) {
          onViewSyncChanged?.call(args);
        }
        return null;
      }
      if (call.method != 'shortcutPressed') return null;
      final arguments = call.arguments;
      if (arguments is! Map) return null;
      final id = arguments['id'];
      if (id is! num) return null;

      final shortcutId = id.toInt();
      if (shortcutId == 1) {
        debugPrint('🔑 Shortcut: toggle window');
        onToggleApp?.call();
      } else if (shortcutId >= 2 && shortcutId <= 10) {
        final index = shortcutId - 1;
        debugPrint('🔑 Shortcut: quick paste #$index');
        onQuickPaste?.call(index);
      }
      return null;
    });
  }

  /// Select a profile. `auto` tries the concrete profiles in order.
  Future<void> applyProfile(String profileId, {bool persist = true}) async {
    final requested = _profileById(profileId) ?? profiles.first;
    _configuredProfileId = requested.id;
    _collisions.clear();
    _statusMessage = 'Checking ${requested.label}…';
    notifyListeners();

    await _unregisterCurrent();

    final candidates = requested.id == 'auto'
        ? profiles.where((profile) => profile.id != 'auto')
        : <ShortcutProfile>[
            requested,
            ...profiles.where(
              (profile) => profile.id != 'auto' && profile.id != requested.id,
            ),
          ];

    ShortcutProfile? selected;
    for (final candidate in candidates) {
      final availability = await _profileAvailability(candidate);
      if (availability.available) {
        selected = candidate;
        break;
      }
      _collisions.add('${candidate.label}: ${availability.reason}');
    }

    if (selected == null) {
      _activeProfileId = '';
      _statusMessage =
          'No preset is available. Choose a different shortcut profile.';
      if (persist) await _persistProfile();
      notifyListeners();
      return;
    }

    // Register FIRST, then probe. Carbon RegisterEventHotKey is the
    // authoritative availability oracle: if another app owns the combo the
    // register call itself fails, which lands us in the catch below and
    // walks the fallback ladder. The old order (probe via temporary
    // registration, then unregister) raced: with Swift receiving the probe
    // as a flat {keyCode, modifiers} map it read keyCode=0/modifiers=[] and
    // every profile reported "unavailable", so macOS never registered
    // anything and Option+V was dead on every launch.
    try {
      await _registerProfile(selected);
      _activeProfileId = selected.id;
      _statusMessage = requested.id == selected.id
          ? 'Active and available'
          : 'Fallback active: ${selected.modifierLabel} + V';
    } catch (error) {
      _activeProfileId = '';
      _statusMessage = 'Could not register ${selected.label}: $error';
      _collisions.add(_statusMessage);
      await _unregisterCurrent();
    }

    if (persist) await _persistProfile();
    notifyListeners();
  }

  Future<void> _persistProfile() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_profilePreference, _configuredProfileId);
  }

  Future<void> _registerProfile(ShortcutProfile profile) async {
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      final shortcuts = <Map<String, dynamic>>[
        {
          'id': 1,
          'keyCode': _macOSCarbonKeyCode(LogicalKeyboardKey.keyV),
          'modifiers': _nativeModifierNames(profile.modifiers),
        },
      ];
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
      for (int index = 0; index < digitKeys.length; index++) {
        shortcuts.add({
          'id': index + 2,
          'keyCode': _macOSCarbonKeyCode(digitKeys[index]),
          'modifiers': _nativeModifierNames(profile.modifiers),
        });
      }

      final response = await _availabilityChannel.invokeMethod<dynamic>(
        'registerShortcuts',
        <String, dynamic>{'shortcuts': shortcuts},
      );
      final registered = response is Map && response['registered'] == true;
      if (!registered) {
        final status = response is Map ? response['status'] : null;
        throw StateError(
            'Native shortcut registration failed (status: $status)');
      }
      _nativeShortcutsRegistered = true;
      debugPrint(
        '✅ Registered ${shortcuts.length} shortcuts: '
        '${profile.modifierLabel}',
      );
      return;
    }

    try {
      final toggleKey = HotKey(
        key: LogicalKeyboardKey.keyV,
        modifiers: profile.modifiers,
        scope: HotKeyScope.system,
      );
      await hotKeyManager.register(
        toggleKey,
        keyDownHandler: (_) {
          debugPrint('🔑 Shortcut: toggle window');
          onToggleApp?.call();
        },
      );
      _registeredHotKeys.add(toggleKey);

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
      for (int index = 0; index < digitKeys.length; index++) {
        final pasteKey = HotKey(
          key: digitKeys[index],
          modifiers: profile.modifiers,
          scope: HotKeyScope.system,
        );
        await hotKeyManager.register(
          pasteKey,
          keyDownHandler: (_) {
            debugPrint('🔑 Shortcut: quick paste #${index + 1}');
            onQuickPaste?.call(index + 1);
          },
        );
        _registeredHotKeys.add(pasteKey);
      }
    } catch (_) {
      await _unregisterCurrent();
      rethrow;
    }
    debugPrint(
      '✅ Registered ${_registeredHotKeys.length} shortcuts: '
      '${profile.modifierLabel}',
    );
  }

  Future<void> _unregisterCurrent() async {
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      if (!_nativeShortcutsRegistered) return;
      await _availabilityChannel.invokeMethod<void>('unregisterShortcuts');
      _nativeShortcutsRegistered = false;
      return;
    }
    if (_registeredHotKeys.isNotEmpty) {
      await hotKeyManager.unregisterAll();
      _registeredHotKeys.clear();
    }
  }

  Future<_Availability> _profileAvailability(ShortcutProfile profile) async {
    const keys = [
      LogicalKeyboardKey.keyV,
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

    for (final key in keys) {
      if (!await _isAvailable(key, profile.modifiers)) {
        return _Availability(
          false,
          '${_keyLabel(key)} is owned by macOS or another application',
        );
      }
    }
    return const _Availability(true, 'Available');
  }

  Future<bool> _isAvailable(
    LogicalKeyboardKey key,
    List<HotKeyModifier> modifiers,
  ) async {
    // Native registration (below) is the authoritative check: Carbon
    // RegisterEventHotKey fails when the combo is taken. This probe is now
    // advisory-only and kept for diagnostics.
    if (defaultTargetPlatform != TargetPlatform.macOS) return true;
    try {
      final result = await _availabilityChannel.invokeMethod<dynamic>(
        'checkAvailability',
        <String, dynamic>{
          'shortcuts': [
            {
              'id': 0,
              'keyCode': _macOSCarbonKeyCode(key),
              'modifiers':
                  modifiers.map((modifier) => modifier.name).toList(),
            },
          ],
        },
      );
      if (result is Map && result['results'] is List) {
        final results = (result['results'] as List)
            .whereType<Map>()
            .toList(growable: false);
        if (results.isNotEmpty) return results.first['available'] == true;
      }
      return true;
    } catch (error) {
      // The native checker is optional on non-macOS platforms. Registration
      // below still protects us from a plugin-level failure.
      debugPrint('⚠️ Cannot query shortcut availability: $error');
      return true;
    }
  }

  ShortcutProfile? _profileById(String id) {
    for (final profile in profiles) {
      if (profile.id == id) return profile;
    }
    return null;
  }

  String _keyLabel(LogicalKeyboardKey key) =>
      key.keyLabel.isEmpty ? (key.debugName ?? 'key') : key.keyLabel;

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

  /// Carbon virtual key codes for the keys supported by our profiles.
  ///
  /// Keeping this tiny mapping local avoids depending on the implementation
  /// details of hotkey_manager's transitive packages. The values are Apple's
  /// kVK_ANSI_* constants and match the values passed to the plugin.
  int _macOSCarbonKeyCode(LogicalKeyboardKey key) {
    const codes = <int, int>{
      0x76: 0x09, // V
      0x31: 0x12, // 1
      0x32: 0x13, // 2
      0x33: 0x14, // 3
      0x34: 0x15, // 4
      0x35: 0x17, // 5
      0x36: 0x16, // 6
      0x37: 0x1a, // 7
      0x38: 0x1c, // 8
      0x39: 0x19, // 9
    };
    final code = codes[key.keyId];
    if (code == null) {
      throw ArgumentError.value(key, 'key', 'Unsupported macOS shortcut key');
    }
    return code;
  }

  /// Check if Launch at Login is enabled natively on macOS
  Future<bool> getLaunchAtLogin() async {
    if (defaultTargetPlatform != TargetPlatform.macOS) return false;
    try {
      final result = await _availabilityChannel.invokeMethod('getLaunchAtLogin');
      return result == true;
    } catch (e) {
      debugPrint('⚠️ Failed to query launch at login: $e');
      return false;
    }
  }

  /// Toggle Launch at Login natively on macOS
  Future<bool> setLaunchAtLogin(bool enable) async {
    if (defaultTargetPlatform != TargetPlatform.macOS) return false;
    try {
      final result = await _availabilityChannel.invokeMethod('setLaunchAtLogin', {
        'enable': enable,
      });
      return result == true;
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

class ShortcutProfile {
  const ShortcutProfile({
    required this.id,
    required this.label,
    required this.modifiers,
  });

  final String id;
  final String label;
  final List<HotKeyModifier> modifiers;

  String get modifierLabel {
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
}

class _Availability {
  const _Availability(this.available, this.reason);

  final bool available;
  final String reason;
}
