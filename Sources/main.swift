import AppKit
import ApplicationServices

let engine = GestureEngine()
var eventTap: CFMachPort?

// MARK: - Event tap: freezes the cursor / swallows clicks while gesturing

private let tapCallback: CGEventTapCallBack = { _, type, event, _ in
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    if type == .keyDown {
        engine.noteKeyPress()   // only for palm rejection; keys never trigger gestures
        return Unmanaged.passUnretained(event)
    }
    if engine.shouldSuppress(eventType: type.rawValue, location: event.location) { return nil }
    return Unmanaged.passUnretained(event)
}

func installEventTap() -> Bool {
    if eventTap != nil { return true }
    let types: [UInt32] = [
        CGEventType.mouseMoved.rawValue,
        CGEventType.leftMouseDown.rawValue, CGEventType.leftMouseUp.rawValue, CGEventType.leftMouseDragged.rawValue,
        CGEventType.rightMouseDown.rawValue, CGEventType.rightMouseUp.rawValue, CGEventType.rightMouseDragged.rawValue,
        CGEventType.scrollWheel.rawValue,
        CGEventType.keyDown.rawValue,
        29, // NSEventTypeGesture (pinch/rotate/smart-zoom while gesturing)
    ]
    let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1)) }
    guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                      options: .defaultTap, eventsOfInterest: mask,
                                      callback: tapCallback, userInfo: nil) else { return false }
    let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    eventTap = tap
    Log.info("Event tap installed")
    return true
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var enabledItem: NSMenuItem!
    private var permissionItem: NSMenuItem!
    private var statusLine: NSMenuItem!
    private var permissionTimer: Timer?
    private var teachMenu: NSMenu!
    /// Shapes you can teach: (internal name, what to show).
    private let teachable: [(String, String)] = [
        ("c", "C"), ("s", "S"), ("triangle", "Triangle"), ("circle", "Circle"), ("w", "W"), ("p", "P"),
        ("a", "small a"), ("envelope", "Envelope ✉️"), ("b", "B"), ("d", "D"), ("l", "L"),
        ("swipeDown", "1"), ("2", "2"), ("3", "3"), ("4", "4"), ("5", "5"), ("6", "6"), ("7", "7"), ("8", "8"), ("9", "9"),
    ]

    func applicationDidFinishLaunching(_ note: Notification) {
        ConfigStore.load()
        setupMenu()
        ClipboardHistory.shared.start()
        AppSwitcher.shared.start()
        PersonalShapes.load()

        gTouchHandler = { device, touches in engine.process(device: device, touches: touches) }
        if Multitouch.shared.isAvailable {
            Multitouch.shared.start()
            Multitouch.shared.watchForNewDevices()
        } else {
            Log.info("MultitouchSupport.framework not available")
        }

        // Accessibility is needed to post keys/media keys and to freeze the cursor.
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(opts) { Log.info("Waiting for Accessibility permission…") }
        tryInstallTap()

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Multitouch.shared.scheduleRestart(after: 2)
        }
        ws.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { _ in
            Multitouch.shared.scheduleRestart(after: 1)
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"),
                                                            object: nil, queue: .main) { _ in
            Multitouch.shared.scheduleRestart(after: 1)
        }
    }

    private func tryInstallTap() {
        if AXIsProcessTrusted() && installEventTap() {
            permissionTimer?.invalidate()
            permissionTimer = nil
            refreshMenu()
            return
        }
        refreshMenu()
        if permissionTimer == nil {
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                self?.tryInstallTap()
            }
        }
    }

    // MARK: menu

    private func setupMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "hand.draw", accessibilityDescription: "GestureZones")
        statusItem.button?.image?.isTemplate = true

        let menu = NSMenu()
        menu.delegate = self
        statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        permissionItem = NSMenuItem(title: "⚠️ Grant Accessibility permission…", action: #selector(openAccessibility), keyEquivalent: "")
        menu.addItem(permissionItem)
        menu.addItem(.separator())
        enabledItem = NSMenuItem(title: "Enabled", action: #selector(toggleEnabled), keyEquivalent: "e")
        menu.addItem(enabledItem)
        let teach = NSMenuItem(title: "Teach My Handwriting", action: nil, keyEquivalent: "")
        teachMenu = NSMenu()
        teach.submenu = teachMenu
        menu.addItem(teach)
        menu.addItem(NSMenuItem(title: "Edit Settings…", action: #selector(editSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "Reload Settings", action: #selector(reloadSettings), keyEquivalent: "r"))
        menu.addItem(NSMenuItem(title: "Restart Trackpad Listener", action: #selector(restartTouch), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Open Log", action: #selector(openLog), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit GestureZones", action: #selector(quit), keyEquivalent: "q"))
        for item in menu.items where item.action != nil { item.target = self }
        statusItem.menu = menu
        refreshMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshMenu()
        rebuildTeachMenu()
    }

    private func rebuildTeachMenu() {
        teachMenu.removeAllItems()
        let info = NSMenuItem(title: "Draw a shape 5 times your way, so it's always recognized", action: nil, keyEquivalent: "")
        info.isEnabled = false
        teachMenu.addItem(info)
        teachMenu.addItem(.separator())
        for (i, (name, label)) in teachable.enumerated() {
            let n = PersonalShapes.count(name)
            let item = NSMenuItem(title: n > 0 ? "\(label)  ✓ learned" : label, action: #selector(teachShape(_:)), keyEquivalent: "")
            item.tag = i
            item.target = self
            teachMenu.addItem(item)
        }
        teachMenu.addItem(.separator())
        let stop = NSMenuItem(title: "Stop Teaching", action: #selector(stopTeaching), keyEquivalent: "")
        stop.target = self
        teachMenu.addItem(stop)
        let forget = NSMenuItem(title: "Forget My Handwriting", action: #selector(forgetHandwriting), keyEquivalent: "")
        forget.target = self
        teachMenu.addItem(forget)
    }

    @objc private func teachShape(_ sender: NSMenuItem) {
        let (name, label) = teachable[sender.tag]
        PersonalShapes.forget(name)   // start fresh for this shape
        engine.startTeaching(name, label: label)
    }

    @objc private func stopTeaching() { engine.stopTeaching() }

    @objc private func forgetHandwriting() {
        PersonalShapes.forget()
        HUD.shared.show(symbol: "trash", text: "Forgot your handwriting")
    }

    private func refreshMenu() {
        guard statusLine != nil else { return }
        let key = ConfigStore.current.modifier.capitalized
        let devs = Multitouch.shared.deviceCount
        let how = engine.direct ? "Direct gestures (hold ⌘ to pause)" : "Hold \(key) + use trackpad"
        statusLine.title = "\(how) · \(devs) trackpad\(devs == 1 ? "" : "s")"
        permissionItem.isHidden = AXIsProcessTrusted() && eventTap != nil
        enabledItem.state = engine.enabled ? .on : .off
        statusItem.button?.appearsDisabled = !engine.enabled
    }

    @objc private func toggleEnabled() {
        engine.enabled.toggle()
        refreshMenu()
    }

    @objc private func editSettings() {
        ConfigStore.load()   // make sure the file exists
        NSWorkspace.shared.open([ConfigStore.fileURL],
                                withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                configuration: NSWorkspace.OpenConfiguration())
    }

    @objc private func reloadSettings() {
        ConfigStore.load()
        refreshMenu()
        HUD.shared.show(symbol: "checkmark.circle.fill", text: "Settings reloaded")
    }

    @objc private func restartTouch() {
        Multitouch.shared.scheduleRestart(after: 0.1)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.refreshMenu() }
    }

    @objc private func openLog() {
        let log = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/GestureZones.log")
        NSWorkspace.shared.open(log)
    }

    @objc private func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func quit() {
        // Exit code 0 tells launchd not to relaunch until next login.
        exit(0)
    }
}

// If macOS (e.g. "Quit & Reopen" after a permission prompt) or Finder launched us directly,
// hand over to the LaunchAgent instead, so there's exactly one, auto-restarting copy.
let agentLabel = "com.gesturezones.agent"
let agentPlist = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/LaunchAgents/\(agentLabel).plist")
if ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] != agentLabel,
   FileManager.default.fileExists(atPath: agentPlist.path) {
    let uid = getuid()
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    p.arguments = ["kickstart", "gui/\(uid)/\(agentLabel)"]   // no-op if already running
    try? p.run()
    p.waitUntilExit()
    if p.terminationStatus == 0 { exit(0) }
    // Agent not loaded: load it.
    let b = Process()
    b.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    b.arguments = ["bootstrap", "gui/\(uid)", agentPlist.path]
    try? b.run()
    b.waitUntilExit()
    if b.terminationStatus == 0 { exit(0) }
    // Couldn't hand over: just run here.
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
