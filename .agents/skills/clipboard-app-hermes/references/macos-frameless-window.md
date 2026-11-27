# macOS Frameless Window Patterns (Flutter Desktop)

## window_manager Package

```yaml
# pubspec.yaml dependency
dependencies:
  window_manager: ^0.5.1
```

### Setup (main.dart)

```dart
import 'package:window_manager/window_manager.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();

  WindowOptions options = WindowOptions(
    size: const Size(480, 320),
    minimumSize: const Size(360, 200),
    maximumSize: const Size(800, 500),
    center: true,
    skipTaskbar: false,
    titleBarStyle: TitleBarStyle.hidden,  // removes native titlebar
    alwaysOnTop: true,                    // drawer-style: always visible
  );

  await windowManager.waitUntilReadyToShow(options, () async {
    await windowManager.show();
    await windowManager.focus();
  });

  runApp(MyApp());
}
```

### WindowListener (auto-hide on blur)

```dart
class _MyAppState extends State<MyApp> with WindowListener {
  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowClose() async {
    // Close button = hide, don't destroy
    await windowManager.hide();
  }

  @override
  void onWindowBlur() async {
    // User clicked outside → hide the drawer
    await windowManager.hide();
  }

  @override
  void onWindowFocus() {
    // Refresh data when user opens the window
    context.read<ClipboardProvider>().refresh();
  }
}
```

### Common Operations

```dart
await windowManager.show();
await windowManager.hide();
await windowManager.focus();
await windowManager.isVisible();  // bool
```

### macOS Swift setup (MainFlutterWindow.swift)

```swift
import Cocoa
import FlutterMacOS
import window_manager

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    RegisterGeneratedPlugins(registry: flutterViewController)
    super.awakeFromNib()
  }
}
```

## hotkey_manager Package (Global Shortcuts)

```yaml
dependencies:
  hotkey_manager: ^0.2.3
```

### Usage

```dart
import 'package:hotkey_manager/hotkey_manager.dart';

// Register system-wide shortcut
final toggleKey = HotKey(
  key: LogicalKeyboardKey.keyV,
  modifiers: [HotKeyModifier.shift, HotKeyModifier.alt],
  scope: HotKeyScope.system,
);

await hotKeyManager.register(
  toggleKey,
  keyDownHandler: (hotKey) {
    // Toggle window
    WindowManager.instance.show();
  },
);

// Unregister all on dispose
await hotKeyManager.unregisterAll();
```

### HotKey API

| Parameter | Type | Description |
|-----------|------|-------------|
| `key` | `KeyboardKey` | `LogicalKeyboardKey.keyV`, `.digit1`, etc. |
| `modifiers` | `List<HotKeyModifier>` | `.shift`, `.alt`, `.meta`, `.control` |
| `scope` | `HotKeyScope` | `.system` (global) or `.inapp` (app only) |

### Shortcut Recommendations for macOS

Prefer `Shift+Option+Key` over `Cmd+Shift+Key`. macOS reserves many `Cmd+Shift` combos for system functions (paste without formatting, etc.). `Shift+Option` combos rarely conflict.

| Shortcut | Works? | Risk |
|----------|--------|------|
| `Cmd+Shift+V` | ✅ | Conflicts with "Paste without formatting" in most apps |
| `Shift+Option+1-9` | ✅ | Low conflict risk |
| `Shift+Option+V` | ✅ | Low conflict risk |
| `Ctrl+Shift+V` | ✅ | Same conflict on Win/Linux |

## Key Differences: Frameless on macOS vs Windows/Linux

| Platform | TitleBarStyle.hidden | Drag to move | Resize handles |
|----------|---------------------|--------------|----------------|
| macOS | ✅ Works natively | Must implement via `GesturedDetector` + `window_manager.startDragging()` | Automatic if `maximumSize` is set |
| Windows | ✅ Works | Same | Automatic |
| Linux | ✅ Works | Same | Automatic |

## Common Issues

1. **Build fails after adding window_manager**: The Swift plugin needs to be registered in `MainFlutterWindow.swift`. The `import window_manager` line + `RegisterGeneratedPlugins` call is required. Flutter auto-generates the registration in `GeneratedPluginRegistrant.swift` but the Swift file must call it.

2. **TitleBarStyle.hidden but native buttons (X/[_]/□) still visible**: The titlebar buttons come from the system window chrome. Setting `titleBarStyle: TitleBarStyle.hidden` removes the titlebar but on some macOS versions the traffic light buttons may still appear. Workaround: set window position to offscreen-native or use `NSWindow` `.styleMask` in Swift.

3. **onWindowBlur fires immediately after onWindowFocus during launch**: Occurs on first launch. Add a short debounce or check `isVisible()` before hiding.

4. **Global shortcuts don't work in release build**: Ensure `hotkey_manager` macOS plugin is properly configured in `macos/Podfile` and the app has accessibility permissions in System Settings > Privacy & Security > Accessibility.
