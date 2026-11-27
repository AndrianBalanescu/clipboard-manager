import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSPanel {
  override var canBecomeKey: Bool {
    return true
  }

  override var canBecomeMain: Bool {
    return true
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    // Frameless + transparent for Raycast-like floating modal
    self.isOpaque = false
    self.backgroundColor = .clear
    self.hasShadow = true
    self.isMovableByWindowBackground = false

    // NSPanel / floating accessory configuration
    self.isFloatingPanel = true
    self.becomesKeyOnlyIfNeeded = false
    self.hidesOnDeactivate = false
    self.level = .popUpMenu

    // Borderless style mask removes native title bar and window control buttons,
    // and nonactivatingPanel prevents tiling window managers (Paneru, yabai, AeroSpace)
    // from capturing or managing this transient dock/panel.
    self.styleMask = [.borderless, .resizable, .fullSizeContentView, .nonactivatingPanel]
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden

    // Collection behavior for floating accessory panels:
    // - canJoinAllSpaces: present on all spaces/desktops
    // - fullScreenAuxiliary: present over full-screen spaces
    // - ignoresCycle: tell Paneru/yabai/AeroSpace and macOS window cycler to NEVER tile or cycle this panel
    // - transient: mark as ephemeral utility modal
    // - stationary: do not shift with Exposé / Mission Control
    self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient, .stationary]

    hideTrafficLightButtons()

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }

  private func hideTrafficLightButtons() {
    self.standardWindowButton(.closeButton)?.isHidden = true
    self.standardWindowButton(.miniaturizeButton)?.isHidden = true
    self.standardWindowButton(.zoomButton)?.isHidden = true
    self.standardWindowButton(.closeButton)?.alphaValue = 0
    self.standardWindowButton(.miniaturizeButton)?.alphaValue = 0
    self.standardWindowButton(.zoomButton)?.alphaValue = 0
  }

  override func makeKeyAndOrderFront(_ sender: Any?) {
    super.makeKeyAndOrderFront(sender)
    hideTrafficLightButtons()
  }

  override func orderFrontRegardless() {
    super.orderFrontRegardless()
    hideTrafficLightButtons()
  }

  override func becomeKey() {
    super.becomeKey()
    hideTrafficLightButtons()
  }

  override func becomeMain() {
    super.becomeMain()
    hideTrafficLightButtons()
  }
}
