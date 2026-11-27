import Cocoa
import FlutterMacOS

public class WindowManagerPlugin: NSObject, FlutterPlugin {
    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "window_manager", binaryMessenger: registrar.messenger)
        let instance = WindowManagerPlugin(registrar, channel)
        registrar.addMethodCallDelegate(instance, channel: channel)
    }
    
    private var registrar: FlutterPluginRegistrar!;
    private var channel: FlutterMethodChannel!
    
    // Nil-safe: during a cold launch the FlutterView's NSWindow can still be nil
    // (it is assigned shortly after the engine's first frame, and even later when
    // the app starts non-foregrounded with merged UI+platform threads). The
    // upstream code force-unwraps here, which raises EXC_BREAKPOINT (SIGTRAP) and
    // kills the whole process before any Dart code can react. Return the window
    // as an optional and let callers guard, so the worst case is a no-op instead
    // of a crash.
    private var mainWindow: NSWindow? {
        get {
            return self.registrar.view?.window;
        }
    }
    
    private var _inited: Bool = false
    private var windowManager: WindowManager = WindowManager()
    
    public init(_ registrar: FlutterPluginRegistrar, _ channel: FlutterMethodChannel) {
        super.init()
        self.registrar = registrar
        self.channel = channel
    }
    
    // Nil-safe seeding. Only mark _inited and hand the window to WindowManager
    // once registrar.view?.window is actually non-nil. If it is still nil (early
    // cold launch), we do NOT set _inited, so a later retry can re-seed. The
    // return value lets the Dart side know whether the window is ready and
    // whether it should retry, instead of the process force-unwrapping nil.
    @discardableResult
    private func ensureInitialized() -> Bool {
        if (_inited) {
            return true
        }
        guard let win = mainWindow else {
            // Window not assigned yet. Stay uninitialized and report not-ready.
            return false
        }
        windowManager.mainWindow = win
        windowManager.onEvent = {
            (eventName: String) in
            self._emitEvent(eventName)
        }
        _inited = true
        return true
    }
    
    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let methodName: String = call.method
        let args: [String: Any] = call.arguments as? [String: Any] ?? [:]
        

        // Global nil-window guard: during a cold launch the FlutterView's
        // NSWindow is not yet assigned, and every method below that touches
        // windowManager would force-unwrap nil and raise EXC_BREAKPOINT, killing
        // the process. So before dispatching, make sure the window is ready;
        // if it is not, report false and let the caller (Dart) retry later.
        if methodName != "ensureInitialized" && !_inited {
            if !ensureInitialized() {
                result(false)
                return
            }
        }

        switch (methodName) {
        case "ensureInitialized":
            result(ensureInitialized())
            break
        case "waitUntilReadyToShow":
            windowManager.waitUntilReadyToShow()
            result(true)
            break
        case "getId":
            result(windowManager.getId())
            break
        case "setAsFrameless":
            windowManager.setAsFrameless()
            result(true)
            break
        case "destroy":
            windowManager.destroy()
            result(true)
            break
        case "close":
            windowManager.close()
            result(true)
            break
        case "isPreventClose":
            result(windowManager.isPreventClose())
            break
        case "setPreventClose":
            windowManager.setPreventClose(args)
            result(true)
            break
        case "focus":
            windowManager.focus()
            result(true)
            break
        case "blur":
            windowManager.blur()
            result(true)
            break
        case "isFocused":
            result(windowManager.isFocused())
            break
        case "show":
            windowManager.show()
            result(true)
            break
        case "hide":
            windowManager.hide()
            result(true)
            break
        case "isVisible":
            result(windowManager.isVisible())
            break
        case "isMaximized":
            result(windowManager.isMaximized())
            break
        case "maximize":
            windowManager.maximize()
            result(true)
            break
        case "unmaximize":
            windowManager.unmaximize()
            result(true)
            break
        case "isMinimized":
            result(windowManager.isMinimized())
            break
        case "isMaximizable":
            result(windowManager.isMaximizable())
            break
        case "setMaximizable":
            windowManager.setIsMaximizable(args)
            result(true)
            break
        case "minimize":
            windowManager.minimize()
            result(true)
            break
        case "restore":
            windowManager.restore()
            result(true)
            break
        case "isDockable":
            result(windowManager.isDockable())
            break
        case "isDocked":
            result(windowManager.isDocked())
            break
        case "dock":
            windowManager.dock(args)
            result(true)
            break
        case "undock":
            windowManager.undock()
            result(true)
            break
        case "isFullScreen":
            result(windowManager.isFullScreen())
            break
        case "setFullScreen":
            windowManager.setFullScreen(args)
            result(true)
            break
        case "setAspectRatio":
            windowManager.setAspectRatio(args)
            result(true)
            break
        case "setBackgroundColor":
            windowManager.setBackgroundColor(args)
            result(true)
            break
        case "getBounds":
            result(windowManager.getBounds())
            break
        case "setBounds":
            windowManager.setBounds(args)
            result(true)
            break
        case "setMinimumSize":
            windowManager.setMinimumSize(args)
            result(true)
            break
        case "setMaximumSize":
            windowManager.setMaximumSize(args)
            result(true)
            break
        case "isResizable":
            result(windowManager.isResizable())
            break
        case "setResizable":
            windowManager.setResizable(args)
            result(true)
            break
        case "isMovable":
            result(windowManager.isMovable())
            break
        case "setMovable":
            windowManager.setMovable(args)
            result(true)
            break
        case "isMinimizable":
            result(windowManager.isMinimizable())
            break
        case "setMinimizable":
            windowManager.setMinimizable(args)
            result(true)
            break
        case "isClosable":
            result(windowManager.isClosable())
            break
        case "setClosable":
            windowManager.setClosable(args)
            result(true)
            break
        case "isAlwaysOnTop":
            result(windowManager.isAlwaysOnTop())
            break
        case "setAlwaysOnTop":
            windowManager.setAlwaysOnTop(args)
            result(true)
            break
        case "getTitle":
            result(windowManager.getTitle())
            break
        case "setTitle":
            windowManager.setTitle(args)
            result(true)
            break
        case "setTitleBarStyle":
            windowManager.setTitleBarStyle(args)
            result(true)
            break
        case "getTitleBarHeight":
            result(windowManager.getTitleBarHeight())
            break
        case "isSkipTaskbar":
            result(windowManager.isSkipTaskbar())
            break
        case "setSkipTaskbar":
            windowManager.setSkipTaskbar(args)
            result(true)
            break
        case "setBadgeLabel":
            windowManager.setBadgeLabel(args)
            result(true)
            break
        case "setProgressBar":
            windowManager.setProgressBar(args)
            result(true)
            break
        case "isVisibleOnAllWorkspaces":
            result(windowManager.isVisibleOnAllWorkspaces())
            break
        case "setVisibleOnAllWorkspaces":
            windowManager.setVisibleOnAllWorkspaces(args)
            result(true)
            break
        case "hasShadow":
            result(windowManager.hasShadow())
            break
        case "setHasShadow":
            windowManager.setHasShadow(args)
            result(true)
            break
        case "getOpacity":
            result(windowManager.getOpacity())
            break
        case "setOpacity":
            windowManager.setOpacity(args)
            result(true)
            break
        case "setBrightness":
            windowManager.setBrightness(args)
            result(true)
            break
        case "setIgnoreMouseEvents":
            windowManager.setIgnoreMouseEvents(args)
            result(true)
            break
        case "startDragging":
            windowManager.startDragging()
            result(true)
            break
        default:
            result(FlutterMethodNotImplemented)
        }
    }
    
    public func _emitEvent(_ eventName: String) {
        let args: NSDictionary = [
            "eventName": eventName,
        ]
        channel.invokeMethod("onEvent", arguments: args, result: nil)
    }
}
