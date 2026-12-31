import Cocoa
import ApplicationServices
import FlutterMacOS
import Vision
import ImageIO
import Carbon
import ServiceManagement
import UserNotifications
import desktop_multi_window

@main
class AppDelegate: FlutterAppDelegate {
  private static let shortcutProbeSignature: OSType = 0x434C5052 // "CLPR"
  private static let shortcutSignature: OSType = 0x434C5048 // "CLPH"
  private var shortcutProbeCounter: UInt32 = 0
  private var registeredShortcuts: [UInt32: EventHotKeyRef] = [:]
  private var shortcutEventHandler: EventHandlerRef?
  // Strong references: a FlutterMethodChannel is deallocated unless something
  // holds it, and the weak boxes let the only channel die — which silently
  // killed every global hotkey ("No shortcut channel registered").
  private var shortcutChannels: [FlutterMethodChannel] = []
  private var statusItem: NSStatusItem?

  /// Cross-process signal: "the user launched the app again, bring the dock up".
  /// The resident instance is an accessory with a hidden window, so a plain
  /// `activate()` shows nothing and the user concludes the app never started.
  private static let showWindowNotification =
    Notification.Name("com.example.clipboardManager.showMainWindow")

  /// macOS suppresses notification banners while the app is active unless a
  /// `UNUserNotificationCenterDelegate` explicitly presents them. The clipboard
  /// dock is always-on-top, so without this the capture-failure notifications
  /// would be invisible in exactly the state where the user is looking at the
  /// app — the opposite of the intent.
  private let notificationPresenter = ForegroundNotificationPresenter()

  /// Flutter's debug runner can launch the bundle directly, bypassing macOS's
  /// normal LaunchServices single-instance handoff. Refuse that duplicate
  /// process and bring the resident instance forward instead.
  private func activateExistingInstanceIfNeeded() -> Bool {
    let bundleIdentifier = Bundle.main.bundleIdentifier
    guard let bundleIdentifier else { return false }
    let otherInstances = NSRunningApplication.runningApplications(
      withBundleIdentifier: bundleIdentifier
    ).filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    guard let existing = otherInstances.first else { return false }
    existing.activate(options: [.activateIgnoringOtherApps])
    // Wake the resident instance's dock window. Without this the second launch
    // looks like a no-op: the app is an accessory, its window is hidden, and
    // activating an accessory shows nothing.
    DistributedNotificationCenter.default().postNotificationName(
      Self.showWindowNotification,
      object: nil,
      userInfo: nil,
      deliverImmediately: true
    )
    return true
  }

  @objc private func handleShowWindowNotification(_ note: Notification) {
    // Show natively instead of routing through Dart's toggle: the resident
    // instance is an accessory whose window is hidden, and a toggle whose
    // visibility state is stale would hide it again (nothing appears).
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      NSLog("👋 Second launch detected; revealing the clipboard dock")
      if let window = self.mainFlutterWindow {
        window.setIsVisible(true)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
      } else {
        self.showMainWindow()
      }
    }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  /// A hidden Flutter window does not reliably become key again when the user
  /// selects the app from Spotlight, Dock, or Finder. Re-show it explicitly.
  override func applicationShouldHandleReopen(
    _ sender: NSApplication,
    hasVisibleWindows flag: Bool
  ) -> Bool {
    if !flag { showMainWindow() }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  /// Give the app-menu "Preferences…" item a real target/action so ⌘, is
  /// forwarded to the main Flutter engine instead of being swallowed by Cocoa.
  private func wirePreferencesMenuItem() {
    guard let appMenu = NSApp.mainMenu?.items.first?.submenu,
          let prefItem = appMenu.items.first(where: { $0.keyEquivalent == "," }) else {
      NSLog("⚠️ Preferences menu item not found; ⌘, will not open settings")
      return
    }
    prefItem.target = self
    prefItem.action = #selector(openPreferencesFromMenu(_:))
  }

  /// Native menu action: notify the first (main) engine's shortcut channel.
  /// Sub-engines (settings window etc.) register channels too; only the main
  /// engine may spawn/focus the settings window.
  @objc private func openPreferencesFromMenu(_ sender: Any?) {
    guard let channel = liveShortcutChannels().first else {
      NSLog("⚠️ No shortcut channel registered; cannot forward ⌘, to Flutter")
      return
    }
    channel.invokeMethod("openSettings", arguments: nil)
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    if activateExistingInstanceIfNeeded() {
      // Give the distributed notification a moment to be delivered before this
      // process exits; the resident instance is the one that shows the window.
      Thread.sleep(forTimeInterval: 0.25)
      NSApp.terminate(nil)
      return
    }
    NSApp.setActivationPolicy(.accessory)
    setupStatusItem()
    selfHealLaunchAtLogin()
    UNUserNotificationCenter.current().delegate = notificationPresenter

    // A second launch (Dock/Finder/`open`) must reveal the resident dock.
    DistributedNotificationCenter.default().addObserver(
      self,
      selector: #selector(handleShowWindowNotification(_:)),
      name: Self.showWindowNotification,
      object: nil
    )
    NSLog("👀 Listening for second-launch reveal notifications")

    guard let controller = mainFlutterWindow?.contentViewController as? FlutterViewController else {
      return
    }

    installAppChannels(messenger: controller.engine.binaryMessenger)

    // Route the native app-menu "Preferences… ⌘," item into Flutter. Without a
    // target/action, Cocoa consumes the ⌘, key equivalent and it never reaches
    // the Flutter KeyboardListener, so the in-app shortcut silently no-ops.
    wirePreferencesMenuItem()

    // desktop_multi_window spawns secondary engines (e.g. the settings window)
    // with their own binaryMessenger and engine isolate. Without re-registering
    // plugins and app channels on them, every native call (shared_preferences,
    // shortcuts, ocr, pasteboard) throws MissingPluginException or channel-error.
    FlutterMultiWindowPlugin.setOnWindowCreatedCallback { [weak self] controller in
      RegisterGeneratedPlugins(registry: controller)
      self?.installAppChannels(messenger: controller.engine.binaryMessenger)
    }

    // `FlutterAppDelegate` in the macOS Flutter SDK does not implement
    // `applicationDidFinishLaunching:` — its own bootstrap runs from
    // `applicationWillFinishLaunching:`. Calling super here therefore raises
    // `NSInvalidArgumentException` ("unrecognized selector"), which aborts the
    // LaunchServices (Finder/Dock) launch path before the Flutter engine
    // starts: the process stays alive but Dart main() never runs, so PocketBase
    // never boots. Forward only when the superclass really implements it.
    let didFinishLaunchingSelector =
      #selector(NSApplicationDelegate.applicationDidFinishLaunching(_:))
    if FlutterAppDelegate.instancesRespond(to: didFinishLaunchingSelector) {
      super.applicationDidFinishLaunching(notification)
    }
  }

  private func setupStatusItem() {
    statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    guard let button = statusItem?.button else { return }

    if #available(macOS 11.0, *) {
      let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
      let image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "Clipboard Manager")?
        .withSymbolConfiguration(config)
      image?.isTemplate = true
      button.image = image
    } else {
      button.title = "📋"
    }
    button.target = self
    button.action = #selector(statusItemClicked(_:))
    button.sendAction(on: [.leftMouseUp, .rightMouseUp])
  }

  @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
    let event = NSApp.currentEvent
    if event?.type == .rightMouseUp || (event?.modifierFlags.contains(.control) == true) {
      showStatusContextMenu()
    } else {
      toggleMainWindow()
    }
  }

  private func showStatusContextMenu() {
    let menu = NSMenu()

    let toggleItem = NSMenuItem(title: "Toggle Clipboard", action: #selector(toggleMainWindow), keyEquivalent: "")
    toggleItem.target = self
    menu.addItem(toggleItem)

    let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openPreferencesFromMenu(_:)), keyEquivalent: ",")
    settingsItem.target = self
    menu.addItem(settingsItem)

    menu.addItem(NSMenuItem.separator())

    let launchAtLoginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin(_:)), keyEquivalent: "")
    launchAtLoginItem.target = self
    if #available(macOS 13.0, *) {
      launchAtLoginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }
    menu.addItem(launchAtLoginItem)

    menu.addItem(NSMenuItem.separator())

    let quitItem = NSMenuItem(title: "Quit Clipboard Manager", action: #selector(quitApp), keyEquivalent: "q")
    quitItem.target = self
    menu.addItem(quitItem)

    statusItem?.menu = menu
    statusItem?.button?.performClick(nil)
    DispatchQueue.main.async { [weak self] in
      self?.statusItem?.menu = nil
    }
  }

  @objc private func toggleLaunchAtLogin(_ sender: NSMenuItem) {
    if #available(macOS 13.0, *) {
      let service = SMAppService.mainApp
      do {
        if service.status == .enabled {
          try service.unregister()
          UserDefaults.standard.set(false, forKey: Self.launchAtLoginOptOutKey)
          sender.state = .off
        } else {
          try service.register()
          UserDefaults.standard.set(true, forKey: Self.launchAtLoginOptOutKey)
          sender.state = .on
        }
      } catch {
        NSLog("⚠️ Failed to toggle launch at login: \(error)")
      }
    }
  }

  static let launchAtLoginOptOutKey = "launchAtLoginOptOut"

  /// Keep the app "always on": re-register the login item whenever it is
  /// missing unless the user explicitly opted out from the tray menu.
  /// macOS silently clears SMAppService registrations when an app is moved,
  /// renamed, or rebuilt (new code signature), which is exactly what happens
  /// during development rebuilds — without this, the app stops launching at
  /// login after the first rebuild and the user perceives it as "never on".
  private func selfHealLaunchAtLogin() {
    guard #available(macOS 13.0, *) else { return }
    let service = SMAppService.mainApp
    let optedOut = UserDefaults.standard.bool(forKey: Self.launchAtLoginOptOutKey)
    guard !optedOut else { return }
    switch service.status {
    case .enabled:
      NSLog("✅ Launch at login already enabled")
      return
    case .requiresApproval:
      NSLog("⚠️ Launch at login requires user approval in System Settings")
    default:
      do {
        try service.register()
        NSLog("✅ Launch at login (re)registered")
      } catch {
        NSLog("⚠️ Could not register launch at login: \(error)")
      }
    }
  }

  @objc private func quitApp() {
    NSApp.terminate(nil)
  }

  /// Prunes channels whose engine was torn down (secondary windows) so
  /// broadcasts do not accumulate dead references for the life of the process.
  private func liveShortcutChannels() -> [FlutterMethodChannel] {
    return shortcutChannels
  }

  private func installAppChannels(messenger: FlutterBinaryMessenger) {
    let ocrChannel = FlutterMethodChannel(
      name: "clipboard_app/ocr",
      binaryMessenger: messenger
    )

    let shortcutChannel = FlutterMethodChannel(
      name: "clipboard_app/shortcuts",
      binaryMessenger: messenger
    )
    shortcutChannels.append(shortcutChannel)

    let pasteboardChannel = FlutterMethodChannel(
      name: "clipboard_app/pasteboard",
      binaryMessenger: messenger
    )

    pasteboardChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "getChangeCount":
        result(NSPasteboard.general.changeCount)
      case "getSourceApp":
        let app = NSWorkspace.shared.frontmostApplication
        result(app?.localizedName ?? "Unknown")
      case "getFilePaths":
        // Extract file URLs when Finder (or any app) copies actual files.
        // Returns newline-joined file:// paths, or nil when no files present.
        let pb = NSPasteboard.general
        let urls = pb.readObjects(forClasses: [NSURL.self],
                                  options: [.urlReadingFileURLsOnly: true]) as? [URL]
        if let urls, !urls.isEmpty {
          // Preserve the user's pasteboard order — do NOT sort: Finder
          // multi-select order is meaningful (copy consent asymmetry fix).
          result(urls.map { $0.absoluteString }.joined(separator: "\n"))
        } else {
          result(nil)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let notificationsChannel = FlutterMethodChannel(
      name: "clipboard_app/notifications",
      binaryMessenger: messenger
    )

    notificationsChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "requestAuthorization":
        if #available(macOS 10.14, *) {
          UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .sound]
          ) { granted, _ in
            DispatchQueue.main.async { result(granted) }
          }
        } else {
          result(false)
        }
      case "show":
        let args = call.arguments as? [String: Any] ?? [:]
        let title = args["title"] as? String ?? "ClipboardApp"
        let body = args["body"] as? String ?? ""
        if #available(macOS 10.14, *) {
          let content = UNMutableNotificationContent()
          content.title = title
          content.body = body
          content.sound = .default
          let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
          )
          UNUserNotificationCenter.current().add(request) { error in
            DispatchQueue.main.async { result(error == nil) }
          }
        } else {
          result(false)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    shortcutChannel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(
          code: "UNAVAILABLE",
          message: "App delegate is unavailable",
          details: nil
        ))
        return
      }

      switch call.method {
      case "checkAvailability":
        // Dart sends {"shortcuts": [{id, keyCode, modifiers: [String]}]}.
        let arguments = call.arguments as? [String: Any] ?? [:]
        let shortcuts = arguments["shortcuts"] as? [[String: Any]] ?? []
        result(["results": self.checkShortcutsAvailability(shortcuts)])
      case "registerShortcuts":
        // Dart sends {"shortcuts": [...]} for the same registration path the
        // probe uses; "registerProfile" is kept as a legacy alias.
        let arguments = call.arguments as? [String: Any] ?? [:]
        let shortcuts = arguments["shortcuts"] as? [[String: Any]] ?? []
        result(self.registerShortcuts(shortcuts))
      case "registerProfile":
        let arguments = call.arguments as? [String: Any] ?? [:]
        let shortcuts = arguments["shortcuts"] as? [[String: Any]] ?? []
        result(self.registerShortcuts(shortcuts))
      case "unregisterShortcuts":
        self.unregisterShortcuts()
        result(true)
      case "unregisterProfile":
        self.unregisterShortcuts()
        result(true)
      case "notifyViewSync":
        let payload = call.arguments as? [String: Any] ?? [:]
        for channel in self.liveShortcutChannels() {
          channel.invokeMethod("viewSyncChanged", arguments: payload)
        }
        result(true)
      case "broadcastShortcutState":
        // The main engine owns the single native registration; mirror its
        // resolved profile/status to any open Settings window so the pane shows
        // the real chord instead of a stale "Unavailable".
        let payload = call.arguments as? [String: Any] ?? [:]
        for channel in self.liveShortcutChannels() {
          channel.invokeMethod("shortcutStateChanged", arguments: payload)
        }
        result(true)
      case "broadcastShortcutProfileRequest":
        // A Settings window asks the main engine to apply a profile live.
        let payload = call.arguments as? [String: Any] ?? [:]
        for channel in self.liveShortcutChannels() {
          channel.invokeMethod("shortcutProfileRequested", arguments: payload)
        }
        result(true)
      case "pasteClipboard":
        // Quick paste means paste, not just copy: post ⌘V to whatever app is
        // frontmost. Requires Accessibility/Input Monitoring trust; without it
        // the clipboard is still updated and the user just presses ⌘V.
        let trusted = AXIsProcessTrustedWithOptions(
          ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        )
        guard trusted else {
          result(false)
          return
        }
        // Post a well-formed ⌘ press → V down/up → ⌘ release. Sending only a
        // V event with the command flag leaves Flutter receivers with a
        // phantom "Meta Left pressed" state, which then swallows all typing.
        func postFlags(_ flags: CGEventFlags, keyCode: CGKeyCode) {
          guard let event = CGEvent(source: nil) else { return }
          event.type = .flagsChanged
          event.flags = flags
          event.setIntegerValueField(.keyboardEventKeycode, value: Int64(keyCode))
          event.post(tap: .cghidEventTap)
        }
        func postKey(_ keyCode: CGKeyCode, down: Bool, flags: CGEventFlags) {
          let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: down)
          event?.flags = flags
          event?.post(tap: .cghidEventTap)
        }

        let commandKeyCode: CGKeyCode = 55
        postFlags(.maskCommand, keyCode: commandKeyCode)
        usleep(10000)
        postKey(9, down: true, flags: .maskCommand)
        usleep(15000)
        postKey(9, down: false, flags: .maskCommand)
        usleep(10000)
        postFlags([], keyCode: commandKeyCode)
        result(true)
      case "broadcastShortcutBindingRequest":
        // A Settings window asks the main engine (the registration owner) to
        // apply a recorded chord live.
        let payload = call.arguments as? [String: Any] ?? [:]
        for channel in self.liveShortcutChannels() {
          channel.invokeMethod("shortcutBindingRequested", arguments: payload)
        }
        result(true)
      case "getLaunchAtLogin":
        if #available(macOS 13.0, *) {
          result(SMAppService.mainApp.status == .enabled)
        } else {
          result(false)
        }
      case "setLaunchAtLogin":
        let arguments = call.arguments as? [String: Any] ?? [:]
        let enable = arguments["enable"] as? Bool ?? false
        if #available(macOS 13.0, *) {
          do {
            if enable {
              try SMAppService.mainApp.register()
            } else {
              try SMAppService.mainApp.unregister()
            }
            result(true)
          } catch {
            result(FlutterError(code: "LAUNCH_AT_LOGIN_ERROR", message: error.localizedDescription, details: nil))
          }
        } else {
          result(false)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    ocrChannel.setMethodCallHandler { call, result in
      if call.method != "recognizeText" {
        result(FlutterMethodNotImplemented)
        return
      }

      guard let args = call.arguments as? [String: Any],
            let flutterData = args["imageBytes"] as? FlutterStandardTypedData else {
        result(FlutterError(code: "INVALID_ARGS",
                            message: "Expected imageBytes as FlutterStandardTypedData",
                            details: nil))
        return
      }

      let imageData = flutterData.data

      var cgImage: CGImage?
      if let source = CGImageSourceCreateWithData(imageData as CFData, nil),
         let img = CGImageSourceCreateImageAtIndex(source, 0, nil) {
        cgImage = img
      } else if let image = NSImage(data: imageData) {
        var imageRect = CGRect(x: 0, y: 0, width: image.size.width, height: image.size.height)
        cgImage = image.cgImage(forProposedRect: &imageRect, context: nil, hints: nil)
          ?? (image.representations.first as? NSBitmapImageRep)?.cgImage
      }

      guard let finalCgImage = cgImage else {
        result(FlutterError(code: "IMAGE_DECODE",
                            message: "Failed to decode image data",
                            details: nil))
        return
      }

      let request = VNRecognizeTextRequest { request, error in
        DispatchQueue.main.async {
          if let error = error {
            result(FlutterError(code: "OCR_ERROR",
                                message: error.localizedDescription,
                                details: nil))
            return
          }

          guard let observations = request.results as? [VNRecognizedTextObservation] else {
            result("")
            return
          }

          let text = observations.compactMap {
            $0.topCandidates(1).first?.string
          }.joined(separator: "\n")

          result(text)
        }
      }

      request.recognitionLevel = .accurate
      request.usesLanguageCorrection = true

      DispatchQueue.global(qos: .userInitiated).async {
        let handler = VNImageRequestHandler(cgImage: finalCgImage, options: [:])
        do {
          try handler.perform([request])
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "OCR_EXECUTION_ERROR",
                                message: error.localizedDescription,
                                details: nil))
          }
        }
      }
    }
  }

  private func checkShortcutsAvailability(_ shortcuts: [[String: Any]]) -> [[String: Any]] {
    return shortcuts.map { shortcut in
      let id = shortcut["id"] as? Int ?? 0
      let keyCode = UInt32(shortcut["keyCode"] as? Int ?? 0)
      let modifiers = carbonModifiers(from: shortcut["modifiers"] as? [String] ?? [])
      let available = probeShortcut(keyCode: keyCode, modifiers: modifiers)
      return [
        "id": id,
        "available": available,
      ]
    }
  }

  private func probeShortcut(keyCode: UInt32, modifiers: UInt32) -> Bool {
    shortcutProbeCounter &+= 1
    let hotKeyID = EventHotKeyID(
      signature: Self.shortcutProbeSignature,
      id: shortcutProbeCounter
    )
    var eventHotKey: EventHotKeyRef?
    let status = RegisterEventHotKey(
      keyCode,
      modifiers,
      hotKeyID,
      GetEventDispatcherTarget(),
      0,
      &eventHotKey
    )

    if status == noErr, let eventHotKey {
      UnregisterEventHotKey(eventHotKey)
      return true
    }

    return false
  }

  private func registerShortcuts(_ shortcuts: [[String: Any]]) -> [String: Any] {
    unregisterShortcuts()
    NSLog("CLIP-registerShortcuts: requested=\(shortcuts.count)")

    var eventType = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard),
      eventKind: UInt32(kEventHotKeyPressed)
    )
    var handler: EventHandlerRef?
    let installStatus = InstallEventHandler(
      GetEventDispatcherTarget(),
      shortcutEventHandlerCallback,
      1,
      &eventType,
      UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque()),
      &handler
    )

    guard installStatus == noErr, let handler else {
      NSLog("CLIP-registerShortcuts: InstallEventHandler failed status=\(installStatus)")
      return ["registered": false, "status": Int(installStatus)]
    }

    var registered: [UInt32: EventHotKeyRef] = [:]
    var failureStatus: Int = Int(noErr)

    for shortcut in shortcuts {
      let id = UInt32(shortcut["id"] as? Int ?? 0)
      let keyCode = UInt32(shortcut["keyCode"] as? Int ?? 0)
      let modifiers = carbonModifiers(from: shortcut["modifiers"] as? [String] ?? [])
      let hotKeyID = EventHotKeyID(signature: Self.shortcutSignature, id: id)
      var eventHotKey: EventHotKeyRef?
      let status = RegisterEventHotKey(
        keyCode,
        modifiers,
        hotKeyID,
        GetEventDispatcherTarget(),
        0,
        &eventHotKey
      )
      guard status == noErr, let eventHotKey else {
        NSLog("CLIP-registerShortcuts: id=\(id) keyCode=\(keyCode) mods=\(modifiers) FAILED status=\(status)")
        failureStatus = Int(status)
        break
      }
      registered[hotKeyID.id] = eventHotKey
    }

    guard failureStatus == Int(noErr) else {
      for hotKey in registered.values {
        UnregisterEventHotKey(hotKey)
      }
      RemoveEventHandler(handler)
      NSLog("CLIP-registerShortcuts: FAILED after \(registered.count) ok, status=\(failureStatus)")
      return ["registered": false, "status": failureStatus]
    }

    registeredShortcuts = registered
    shortcutEventHandler = handler
    NSLog("CLIP-registerShortcuts: OK registered=\(registered.count)")
    return ["registered": true, "status": Int(noErr)]
  }

  private func unregisterShortcuts() {
    for hotKey in registeredShortcuts.values {
      UnregisterEventHotKey(hotKey)
    }
    registeredShortcuts.removeAll()
    if let shortcutEventHandler {
      RemoveEventHandler(shortcutEventHandler)
      self.shortcutEventHandler = nil
    }
  }

  fileprivate func handleShortcutEvent(_ event: EventRef?) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }

    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
      event,
      UInt32(kEventParamDirectObject),
      UInt32(typeEventHotKeyID),
      nil,
      MemoryLayout<EventHotKeyID>.size,
      nil,
      &hotKeyID
    )
    guard status == noErr, hotKeyID.signature == Self.shortcutSignature else {
      return OSStatus(eventNotHandledErr)
    }

    NSLog("CLIP-shortcutPressed: id=\(hotKeyID.id)")
    for channel in liveShortcutChannels() {
      channel.invokeMethod("shortcutPressed", arguments: [
        "id": Int(hotKeyID.id),
      ])
    }
    return noErr
  }

  private func carbonModifiers(from modifiers: [String]) -> UInt32 {
    var flags: UInt32 = 0
    if modifiers.contains("alt") { flags |= UInt32(optionKey) }
    if modifiers.contains("control") { flags |= UInt32(controlKey) }
    if modifiers.contains("meta") { flags |= UInt32(cmdKey) }
    if modifiers.contains("shift") { flags |= UInt32(shiftKey) }
    if modifiers.contains("capsLock") { flags |= UInt32(alphaLock) }
    if modifiers.contains("fn") { flags |= UInt32(kEventKeyModifierFnMask) }
    return flags
  }

  @objc private func toggleMainWindow() {
    guard let window = mainFlutterWindow else { return }
    if window.isVisible {
      if let channel = liveShortcutChannels().first {
        channel.invokeMethod("toggleApp", arguments: nil)
      } else {
        window.orderOut(nil)
      }
    } else {
      showMainWindow()
    }
  }

  private func showMainWindow() {
    if let channel = liveShortcutChannels().first {
      channel.invokeMethod("toggleApp", arguments: nil)
    } else if let window = mainFlutterWindow {
      window.setIsVisible(true)
      window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }
  }
}

private func shortcutEventHandlerCallback(
  _ nextHandler: EventHandlerCallRef?,
  _ event: EventRef?,
  _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
  guard let userData else { return OSStatus(eventNotHandledErr) }
  let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
  return delegate.handleShortcutEvent(event)
}

/// Presents notifications even while the app is frontmost. Without a delegate,
/// macOS drops banners for an active app, which is the normal state for the
/// always-on-top clipboard dock.
private final class ForegroundNotificationPresenter: NSObject,
  UNUserNotificationCenterDelegate {
  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler:
      @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if #available(macOS 11.0, *) {
      completionHandler([.banner, .sound])
    } else {
      completionHandler([.alert, .sound])
    }
  }
}

