import AppKit
import AVFoundation

// MARK: - Voice recorder (for "hold corner + speak")

final class VoiceRecorder: NSObject {
    private var recorder: AVAudioRecorder?
    private var url: URL?
    private var startedAt = Date()

    /// Starts recording. Calls back on the main thread with (ok, message-if-not-ok).
    func start(_ done: @escaping (Bool, String) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            done(begin(), "Couldn't start the microphone")
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async { done(false, "Mic allowed? Hold the corner again and speak") }
            }
        default:
            done(false, "Allow the microphone: System Settings → Privacy & Security → Microphone")
        }
    }

    private func begin() -> Bool {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("gz-voice-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
        ]
        guard let r = try? AVAudioRecorder(url: file, settings: settings), r.record() else { return false }
        recorder = r
        url = file
        startedAt = Date()
        return true
    }

    /// Stops recording; returns the audio file unless discarded or too short.
    @discardableResult
    func stop(discard: Bool) -> URL? {
        guard let r = recorder, let file = url else { return nil }
        r.stop()
        recorder = nil
        url = nil
        if discard || Date().timeIntervalSince(startedAt) < 0.6 {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
        return file
    }

    var isRecording: Bool { recorder != nil }
}

// MARK: - Clipboard history (kept in memory only, never saved to disk)

final class ClipboardHistory {
    static let shared = ClipboardHistory()
    private(set) var items: [String] = []
    private var lastChange = NSPasteboard.general.changeCount
    private var timer: Timer?
    private let maxItems = 12

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in self?.poll() }
    }

    private func poll() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastChange else { return }
        lastChange = pb.changeCount
        // Skip passwords and other secrets that apps mark as concealed/transient.
        let types = pb.types?.map(\.rawValue) ?? []
        if types.contains("org.nspasteboard.ConcealedType") || types.contains("org.nspasteboard.TransientType") { return }
        guard let s = pb.string(forType: .string), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        items.removeAll { $0 == s }
        items.insert(s, at: 0)
        if items.count > maxItems { items.removeLast(items.count - maxItems) }
    }

    /// Put an item back on the clipboard and paste it into the front app.
    func paste(_ s: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(s, forType: .string)
        lastChange = pb.changeCount
        items.removeAll { $0 == s }
        items.insert(s, at: 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { Keys.post("cmd+v") }
    }
}

final class ClipboardPopup {
    static let shared = ClipboardPopup()
    private var panel: OverlayPanel?
    private let view = ClipboardView()
    private let rowH: CGFloat = 34, width: CGFloat = 460

    func show(_ items: [String], selected: Int?) {
        let rows = max(1, items.count)
        let height = CGFloat(rows) * rowH + 44
        if panel == nil || panel!.frame.height != height {
            panel?.orderOut(nil)
            let p = OverlayPanel(size: NSSize(width: width, height: height))
            p.install(view)
            panel = p
        }
        view.items = items
        view.selected = selected
        view.rowH = rowH
        view.needsDisplay = true
        let vf = OverlayPanel.activeScreen().visibleFrame
        panel!.setFrameOrigin(NSPoint(x: vf.midX - width / 2, y: vf.midY - height / 2))
        panel!.fadeIn()
    }

    func select(_ i: Int?) {
        guard view.selected != i else { return }
        view.selected = i
        view.needsDisplay = true
    }

    func hide() { panel?.fadeOut() }
}

private final class ClipboardView: NSView {
    var items: [String] = []
    var selected: Int?
    var rowH: CGFloat = 34

    override func draw(_ dirtyRect: NSRect) {
        let title = NSAttributedString(string: items.isEmpty ? "Clipboard history is empty" : "Clipboard — slide to pick, lift to paste, slide sideways to cancel",
                                       attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium),
                                                    .foregroundColor: NSColor.white.withAlphaComponent(0.7)])
        title.draw(at: NSPoint(x: 16, y: bounds.height - 26))
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        for (i, item) in items.enumerated() {
            let y = bounds.height - 40 - CGFloat(i + 1) * rowH
            let r = NSRect(x: 8, y: y, width: bounds.width - 16, height: rowH - 4)
            if i == selected {
                NSColor.controlAccentColor.setFill()
                NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
            }
            let line = item.replacingOccurrences(of: "\n", with: " ⏎ ")
            NSAttributedString(string: line, attributes: [.font: NSFont.systemFont(ofSize: 13),
                                                          .foregroundColor: NSColor.white,
                                                          .paragraphStyle: para])
                .draw(in: NSRect(x: r.minX + 10, y: r.minY + 7, width: r.width - 20, height: 18))
        }
    }
}

// MARK: - Fidget spinner (rest 4 fingers, twist to spin)

final class FidgetSpinner {
    static let shared = FidgetSpinner()
    private let size: CGFloat = 260
    private lazy var panel: OverlayPanel = {
        let p = OverlayPanel(size: NSSize(width: size, height: size))
        p.hasShadow = false
        p.contentView = view
        return p
    }()
    private let view = SpinnerView()
    private var timer: Timer?
    private var velocity = 0.0      // degrees per second
    private var touching = false
    private var lastTick = CACurrentMediaTime()
    private var idleSince: Double?

    var isVisible: Bool { timer != nil }

    func show() {
        let vf = OverlayPanel.activeScreen().visibleFrame
        panel.setFrameOrigin(NSPoint(x: vf.midX - size / 2, y: vf.midY - size / 2))
        panel.fadeIn()
        touching = true
        idleSince = nil
        lastTick = CACurrentMediaTime()
        if timer == nil {
            let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    /// Fingers twisted by `degrees` since the last frame.
    func twist(_ degrees: Double, dt: Double) {
        view.angle += degrees
        view.needsDisplay = true
        if dt > 0 {
            let v = degrees / dt
            velocity = velocity * 0.6 + v * 0.4   // smooth so a flick keeps its speed
        }
    }

    /// Fingers lifted: keep spinning on momentum.
    func release() {
        touching = false
        velocity *= 1.6   // a little extra "flick" feel
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = now - lastTick
        lastTick = now
        guard !touching else { return }
        view.angle += velocity * dt
        velocity *= pow(0.55, dt)          // friction: slows smoothly
        view.needsDisplay = true
        if abs(velocity) < 8 {
            if idleSince == nil { idleSince = now }
            if now - idleSince! > 1.2 { stop() }
        } else {
            idleSince = nil
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        velocity = 0
        panel.fadeOut()
    }
}

private final class SpinnerView: NSView {
    var angle = 0.0

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        let armR: CGFloat = 72, lobeR: CGFloat = 38
        ctx.saveGState()
        ctx.translateBy(x: c.x, y: c.y)
        ctx.rotate(by: CGFloat(angle * .pi / 180))
        ctx.setShadow(offset: CGSize(width: 0, height: -3), blur: 12, color: NSColor.black.withAlphaComponent(0.35).cgColor)

        // Body: three arms joined in the middle.
        let accent = NSColor.controlAccentColor
        accent.setFill()
        let body = NSBezierPath()
        for k in 0..<3 {
            let a = CGFloat(k) * 2 * .pi / 3
            let p = CGPoint(x: cos(a) * armR, y: sin(a) * armR)
            body.append(NSBezierPath(ovalIn: CGRect(x: p.x - lobeR, y: p.y - lobeR, width: lobeR * 2, height: lobeR * 2)))
            let arm = NSBezierPath()
            arm.lineWidth = 44
            arm.lineCapStyle = .round
            arm.move(to: .zero)
            arm.line(to: p)
            accent.setStroke()
            arm.stroke()
        }
        body.append(NSBezierPath(ovalIn: CGRect(x: -44, y: -44, width: 88, height: 88)))
        body.fill()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)

        // Bearings.
        for k in 0..<3 {
            let a = CGFloat(k) * 2 * .pi / 3
            let p = CGPoint(x: cos(a) * armR, y: sin(a) * armR)
            NSColor(white: 0.15, alpha: 1).setFill()
            NSBezierPath(ovalIn: CGRect(x: p.x - 22, y: p.y - 22, width: 44, height: 44)).fill()
            NSColor(white: 0.75, alpha: 1).setFill()
            NSBezierPath(ovalIn: CGRect(x: p.x - 14, y: p.y - 14, width: 28, height: 28)).fill()
        }
        NSColor(white: 0.9, alpha: 1).setFill()
        NSBezierPath(ovalIn: CGRect(x: -26, y: -26, width: 52, height: 52)).fill()
        NSColor(white: 0.55, alpha: 1).setFill()
        NSBezierPath(ovalIn: CGRect(x: -12, y: -12, width: 24, height: 24)).fill()
        ctx.restoreGState()
    }
}

// MARK: - Night / Day mode

enum Appearance {
    static func nightMode() {
        setDark(true)
        setNightShift(true)
        Brightness.set(atMost: 0.35)
        HUD.shared.show(symbol: "moon.stars.fill", text: "Night mode")
    }

    static func dayMode() {
        setDark(false)
        setNightShift(false)
        Brightness.set(atLeast: 0.8)
        HUD.shared.show(symbol: "sun.max.fill", text: "Day mode")
    }

    /// Dark/light mode via System Events (macOS asks once for permission).
    static func setDark(_ on: Bool) {
        DispatchQueue.global(qos: .userInitiated).async {
            var err: NSDictionary?
            let src = "tell application \"System Events\" to tell appearance preferences to set dark mode to \(on)"
            NSAppleScript(source: src)?.executeAndReturnError(&err)
            if let err = err { Log.info("Dark mode error: \(err)") }
        }
    }

    /// Night Shift via the private CoreBrightness client.
    static func setNightShift(_ on: Bool) {
        _ = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW)
        guard let cls = NSClassFromString("CBBlueLightClient") as? NSObject.Type else {
            Log.info("Night Shift not available")
            return
        }
        let client = cls.init()
        let sel = NSSelectorFromString("setEnabled:")
        guard client.responds(to: sel) else { return }
        typealias SetEnabled = @convention(c) (AnyObject, Selector, Bool) -> Bool
        let fn = unsafeBitCast(client.method(for: sel), to: SetEnabled.self)
        _ = fn(client, sel, on)
    }
}

// MARK: - Jump to tab N

enum Tabs {
    /// VS Code–style editors switch editor tabs with Ctrl+N; browsers/terminals use ⌘N.
    private static let ctrlApps: Set<String> = [
        "com.microsoft.VSCode", "com.google.antigravity-ide", "com.todesktop.230313mzl4w4u92",
        "com.exafunction.windsurf", "com.microsoft.VSCodeInsiders",
    ]

    static func jump(_ n: Int) {
        let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        let mod = ctrlApps.contains(id) ? "ctrl" : "cmd"
        Keys.post("\(mod)+\(n)")
        HUD.shared.show(symbol: "square.on.square", text: "Tab \(n)")
    }
}

// MARK: - Switch apps by recency (1 = current app, 2 = the one before, …) like ⌘Tab

final class AppSwitcher {
    static let shared = AppSwitcher()
    private var order: [pid_t] = []

    func start() {
        let ws = NSWorkspace.shared
        if let front = ws.frontmostApplication { order = [front.processIdentifier] }
        for app in ws.runningApplications where app.activationPolicy == .regular && !order.contains(app.processIdentifier) {
            order.append(app.processIdentifier)
        }
        ws.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.activationPolicy == .regular else { return }
            self?.order.removeAll { $0 == app.processIdentifier }
            self?.order.insert(app.processIdentifier, at: 0)
        }
        ws.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.order.removeAll { $0 == app.processIdentifier }
        }
    }

    func switchTo(_ n: Int) {
        let me = ProcessInfo.processInfo.processIdentifier
        let apps = order.compactMap { NSRunningApplication(processIdentifier: $0) }
            .filter { !$0.isTerminated && $0.activationPolicy == .regular && $0.processIdentifier != me }
        guard n >= 1, n <= apps.count else {
            HUD.shared.show(symbol: "square.stack.3d.up.slash", text: "No app #\(n) open")
            return
        }
        let app = apps[n - 1]
        let name = app.localizedName ?? "App"
        if let id = app.bundleIdentifier {
            Actions.run("/usr/bin/open", ["-b", id])   // brings it (and its windows) to the front
        } else {
            app.activate()
        }
        HUD.shared.show(symbol: "square.stack.3d.up.fill", text: "\(n) → \(name)")
    }
}

// MARK: - Your own handwriting (taught shapes, saved on this Mac)

enum PersonalShapes {
    private static var url: URL { ConfigStore.directory.appendingPathComponent("my-shapes.json") }
    private(set) static var samples: [String: [[[Double]]]] = [:]   // shape → strokes → [x, y]
    static let perShape = 5

    static func load() {
        if let data = try? Data(contentsOf: url),
           let s = try? JSONDecoder().decode([String: [[[Double]]]].self, from: data) {
            samples = s
        }
        apply()
    }

    static func add(_ name: String, _ points: [CGPoint]) {
        var list = samples[name] ?? []
        list.append(points.map { p -> [Double] in
            let x: Double = (Double(p.x) * 1000).rounded() / 1000
            let y: Double = (Double(p.y) * 1000).rounded() / 1000
            return [x, y]
        })
        if list.count > 8 { list.removeFirst(list.count - 8) }   // keep the latest few
        samples[name] = list
        save()
        apply()
    }

    static func forget(_ name: String? = nil) {
        if let n = name { samples[n] = nil } else { samples = [:] }
        save()
        apply()
    }

    static func count(_ name: String) -> Int { samples[name]?.count ?? 0 }

    private static func save() {
        try? FileManager.default.createDirectory(at: ConfigStore.directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(samples) { try? data.write(to: url) }
    }

    private static func apply() {
        var items: [(name: String, points: [CGPoint])] = []
        for (name, strokes) in samples {
            for s in strokes { items.append((name, s.compactMap { $0.count == 2 ? CGPoint(x: $0[0], y: $0[1]) : nil })) }
        }
        Shapes.setPersonal(items)
    }
}
