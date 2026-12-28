import AppKit

/// Turns raw trackpad frames into zone gestures.
/// modifier = "none" → direct mode: gestures work without holding a key (with safeguards).
/// otherwise → gestures only while that key is held.
final class GestureEngine {
    enum Mode: String {
        case idle        // nothing happening
        case waitLift    // fingers down but not ours; wait until all lift
        case passthrough // modifier + multi-finger or physical click: let macOS handle it
        case pending     // one finger down, not moved enough to decide yet
        case volume, brightness, buttons, scrub, shape
        case voice      // holding bottom-left corner: recording a question
        case clipboard  // holding top-left corner: picking from clipboard history
        case fidget     // 4 fingers: fidget spinner
    }

    var enabled = true
    private(set) var mode: Mode = .idle
    private var device: UInt = 0
    private var trackID: Int32 = -1
    private var start = CGPoint.zero
    private var last = CGPoint.zero
    private var startTime = 0.0
    private var startSize = 0.0
    private var startAxis = 0.0
    private var accum = 0.0
    private var scrubCount = 0
    private var path: [CGPoint] = []
    private var selected: Int?
    /// Keep swallowing clicks briefly after a gesture (tap-to-click fires after lift).
    private var suppressUntil = 0.0
    /// A click that landed while we were still deciding; replayed if it was just a normal click.
    private var heldClick: (type: UInt32, location: CGPoint)?
    private var swallowUpUntil = 0.0
    /// Direct mode: a mouse click happened during this touch (so it's a normal click/drag).
    private var clickSeen = false
    /// Direct mode: time of the last single tap in the top area (play/pause needs a double tap).
    private var lastTopTap = 0.0
    /// Last time a key was typed (palm rejection while typing).
    private var lastKeyTime = 0.0
    /// Last trackpad frame time (to detect frames that stopped arriving).
    private var lastFrameTime = 0.0
    /// Fidget spinner: when 4 resting fingers were first seen, and finger angles last frame.
    private var fidgetCandidate: (time: Double, center: CGPoint)?
    private var fidgetAngles: [Int32: Double] = [:]
    private var clipItems: [String] = []
    /// Teaching mode: the shape being taught and how many samples are done.
    private var teaching: (name: String, label: String, done: Int)?

    func startTeaching(_ name: String, label: String) {
        teaching = (name, label, 0)
        HUD.shared.show(symbol: "graduationcap.fill", text: "Teach \(label): hold in the middle, draw it (1/\(PersonalShapes.perShape))", sticky: true)
    }

    func stopTeaching() {
        teaching = nil
        HUD.shared.hide()
    }

    private var cfg: Config { ConfigStore.current }
    private let moveThreshold = 0.035
    private let tapMaxDuration = 0.45
    private let longPressTime = 0.45
    private let doubleTapWindow = 0.45

    var direct: Bool { cfg.modifier.lowercased() == "none" }

    /// Are gestures allowed right now?
    func gestureKeyActive() -> Bool {
        // Direct mode: only the trackpad matters; the keyboard never affects gestures.
        if direct { return true }
        return modifierDown()
    }

    // MARK: modifier

    func modifierDown() -> Bool {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let want = cfg.modifierFlag
        guard flags.contains(want) else { return false }
        // Require the modifier on its own (so Cmd+Shift etc. stay normal).
        for other in [CGEventFlags.maskCommand, .maskAlternate, .maskControl, .maskShift] where other != want {
            if flags.contains(other) { return false }
        }
        return true
    }

    // MARK: zones

    /// Scrub the video in the tab you're looking at (browser), else send the configured keys.
    private func scrubStep(_ spec: String, seconds: Double) {
        if spec.hasPrefix("keys:"), FrontMedia.seek(seconds: seconds, fallbackKeys: String(spec.dropFirst(5))) { return }
        Actions.perform(spec)
    }

    private func isRightEdge(_ p: CGPoint) -> Bool { p.x > 1 - cfg.edgeWidth }
    private func isLeftEdge(_ p: CGPoint) -> Bool { p.x < cfg.edgeWidth }
    private func isTop(_ p: CGPoint) -> Bool { p.y > 1 - cfg.topBand }
    private func isBottom(_ p: CGPoint) -> Bool { p.y < cfg.bottomBand }
    /// Press-and-hold drawing only starts in the middle of the trackpad.
    private func isMiddle(_ p: CGPoint) -> Bool { p.x > 0.22 && p.x < 0.78 && p.y > 0.22 && p.y < 0.78 }
    /// Has the finger drifted clearly out of the edge its gesture belongs to?
    private func leftItsEdge(_ p: CGPoint) -> Bool {
        let slack = cfg.edgeWidth * 1.8
        switch mode {
        case .volume: return p.x < 1 - slack
        case .brightness: return p.x > slack
        case .scrub: return p.y > cfg.bottomBand * 1.8
        default: return false
        }
    }

    private func isCorner(_ p: CGPoint) -> Bool { (isLeftEdge(p) || isRightEdge(p)) && (isTop(p) || isBottom(p)) }
    /// Corner areas for press-and-hold (a little bigger than the tap corners).
    private func isBottomLeftHold(_ p: CGPoint) -> Bool { p.x < 0.16 && p.y < 0.22 }
    private func isTopLeftHold(_ p: CGPoint) -> Bool { p.x < 0.16 && p.y > 0.78 }

    // MARK: frames

    /// Called for every key press (from the event tap). Only used to ignore palms while typing.
    func noteKeyPress() {
        lastKeyTime = CACurrentMediaTime()
        // Typing while "holding" the voice corner = it was a resting palm, not a question.
        if mode == .voice || mode == .clipboard {
            cancel()
            mode = .waitLift
        }
    }

    func process(device dev: UInt, touches: [Touch]) {
        let now = CACurrentMediaTime()
        defer { lastFrameTime = now }
        // Frames stopped for a while (sleep, device hiccup): drop the gesture without acting.
        if mode != .idle && now - lastFrameTime > 0.3 {
            cancel()
            mode = touches.isEmpty ? .idle : .waitLift
            return
        }
        if !enabled {
            if mode != .idle { cancel() }
            mode = .idle
            return
        }
        if mode != .idle && dev != device { return }   // ignore the other trackpad mid-gesture

        switch mode {
        case .idle:
            guard let t = touches.first else { return }
            device = dev
            if !gestureKeyActive() { mode = .waitLift; return }
            if touches.count > 1 { mode = .passthrough; return }
            // Palm rejection: ignore touches that land while you're typing, and very large contacts.
            if direct && now - lastKeyTime < cfg.typingGuard {
                Log.info("Ignored touch: typing")
                mode = .waitLift; return
            }
            if direct && cfg.palmMaxAxis > 0 && t.majorAxis > cfg.palmMaxAxis {
                Log.info(String(format: "Ignored touch: palm (axis %.1f)", t.majorAxis))
                mode = .waitLift; return
            }
            trackID = t.id
            startSize = t.size
            startAxis = t.majorAxis
            start = CGPoint(x: t.x, y: t.y)
            last = start
            startTime = now
            accum = 0
            scrubCount = 0
            path = [start]
            selected = nil
            heldClick = nil
            clickSeen = false
            mode = .pending

        case .waitLift, .passthrough:
            if touches.isEmpty { mode = .idle; fidgetCandidate = nil; return }
            if mode == .passthrough && direct && cfg.fidgetEnabled && touches.count >= 4 {
                checkFidget(touches, now: now)
            } else {
                fidgetCandidate = nil
            }

        case .fidget:
            if touches.isEmpty {
                FidgetSpinner.shared.release()
                mode = .idle
                return
            }
            spinFidget(touches, now: now)

        default:
            if !gestureKeyActive() {
                cancel()
                mode = touches.isEmpty ? .idle : .waitLift
                return
            }
            guard let t = touches.first(where: { $0.id == trackID }) else {
                finish(now: now)
                mode = touches.isEmpty ? .idle : .waitLift
                return
            }
            if touches.count > 1 && mode != .voice && mode != .clipboard {
                // A second finger = scrolling/zooming, never an edge gesture. Stop right away.
                if mode == .pending || (direct && [.volume, .brightness, .scrub].contains(mode)) {
                    cancel()
                    mode = .passthrough
                    return
                }
            }
            // Direct mode: an edge slide that wanders away from its edge is cursor movement; stop.
            if direct && leftItsEdge(CGPoint(x: t.x, y: t.y)) {
                Log.info("Gesture \(mode.rawValue) stopped: left the edge")
                cancel()
                mode = .passthrough
                return
            }
            update(CGPoint(x: t.x, y: t.y), now: now)
        }
    }

    private func update(_ p: CGPoint, now: Double) {
        if mode == .pending {
            let dx = (p.x - start.x) * 1.6, dy = p.y - start.y   // trackpad aspect correction
            let moved = hypot(dx, dy) > moveThreshold
            if direct && !moved && !clickSeen && now - startTime > cfg.cornerHoldTime {
                if cfg.voiceCornerEnabled && isBottomLeftHold(start) {
                    mode = .voice
                    Log.info("Gesture: voice (hold bottom-left)")
                    AIAnalyzer.shared.beginVoice()
                    return
                }
                if cfg.clipboardCornerEnabled && isTopLeftHold(start) {
                    mode = .clipboard
                    clipItems = Array(ClipboardHistory.shared.items.prefix(8))
                    selected = clipItems.isEmpty ? nil : 0
                    ClipboardPopup.shared.show(clipItems, selected: selected)
                    Log.info("Gesture: clipboard (hold top-left)")
                    return
                }
            }
            if direct && !moved && !clickSeen && isMiddle(start) && now - startTime > longPressTime {
                // Direct mode: press-and-hold, then draw.
                mode = .shape
                path = [p]
                last = p
                InkTrail.shared.begin()
                HUD.shared.show(symbol: "pencil.and.scribble", text: "Draw a shape…")
                Log.info("Gesture: shape (long press)")
                return
            }
            guard moved else { return }
            if direct {
                // Give a second finger time to land (two-finger scroll etc.).
                guard now - startTime > 0.12 else { return }
                if clickSeen { mode = .passthrough; return }   // click-and-drag
                // A finger that rested a while before moving is a resting thumb/palm, not a swipe.
                if now - startTime > cfg.edgeStartWindow { mode = .passthrough; return }
                // Edge slides need a clearly deliberate, straight slide along the edge,
                // while staying inside the edge zone.
                let alongY = abs(p.y - start.y), alongX = abs(p.x - start.x)
                let sideEdge = isRightEdge(start) || isLeftEdge(start)
                let bandEdge = isTop(start) || isBottom(start)
                if sideEdge && alongY > alongX * 1.6 {
                    guard alongY > cfg.edgeActivateDistance else { return }
                    guard alongX < alongY * 0.35, isRightEdge(p) == isRightEdge(start), isLeftEdge(p) == isLeftEdge(start) else {
                        mode = .passthrough; return
                    }
                } else if bandEdge && alongX > alongY * 1.6 {
                    guard alongX > cfg.edgeActivateDistance else { return }
                    guard alongY < alongX * 0.35 else { mode = .passthrough; return }
                } else {
                    mode = .passthrough; return   // anything else is ordinary cursor movement
                }
            }
            let vertical = direct ? abs(dy) > abs(dx) * 1.3 : abs(dy) > abs(dx)
            let horizontal = direct ? abs(dx) > abs(dy) * 1.3 : !vertical
            if vertical && isRightEdge(start) {
                mode = .volume
            } else if vertical && isLeftEdge(start) {
                mode = .brightness
            } else if horizontal && isTop(start) && !cfg.topButtons.isEmpty {
                mode = .buttons
                ButtonStrip.shared.show(cfg.topButtons, selected: nil)
            } else if horizontal && isBottom(start) {
                mode = .scrub
            } else if direct {
                mode = .passthrough   // ordinary cursor movement
                if let click = heldClick { replay(click); heldClick = nil; swallowUpUntil = 0 }
                return
            } else {
                mode = .shape
            }
            Log.info(String(format: "Gesture: %@ (start %.2f,%.2f size %.2f axis %.1f)",
                            mode.rawValue, start.x, start.y, startSize, startAxis))
            last = start
        }

        switch mode {
        case .volume:
            let level = Volume.adjust(by: (p.y - last.y) * cfg.volumeSensitivity)
            let lv = level ?? Volume.get() ?? 0
            HUD.shared.show(symbol: lv == 0 ? "speaker.slash.fill" : lv < 0.33 ? "speaker.wave.1.fill" : lv < 0.66 ? "speaker.wave.2.fill" : "speaker.wave.3.fill", level: lv)
            last = p
        case .brightness:
            let level = Brightness.adjust(by: (p.y - last.y) * cfg.brightnessSensitivity)
            HUD.shared.show(symbol: "sun.max.fill", level: level ?? 0.5)
            last = p
        case .scrub:
            accum += p.x - last.x
            last = p
            let step = max(0.01, cfg.scrubStep)
            while accum >= step {
                scrubStep(cfg.scrubForwardAction, seconds: 5); accum -= step; scrubCount += 1
            }
            while accum <= -step {
                scrubStep(cfg.scrubBackAction, seconds: -5); accum += step; scrubCount -= 1
            }
            if scrubCount != 0 {
                HUD.shared.show(symbol: scrubCount > 0 ? "forward.fill" : "backward.fill",
                                text: (scrubCount > 0 ? "Forward ×" : "Back ×") + "\(abs(scrubCount))")
            }
        case .buttons:
            let n = cfg.topButtons.count
            if p.y < 0.45 {
                selected = nil   // slide down to cancel
            } else {
                let f = (p.x - 0.04) / 0.92
                selected = min(n - 1, max(0, Int(f * Double(n))))
            }
            ButtonStrip.shared.select(selected)
        case .clipboard:
            guard !clipItems.isEmpty else { break }
            if abs(p.x - start.x) > 0.25 {
                selected = nil   // slid sideways: cancel
            } else {
                let i = Int(max(0, (start.y - p.y)) / 0.07)
                selected = min(clipItems.count - 1, i)
            }
            ClipboardPopup.shared.select(selected)
        case .voice:
            break   // just listening until the finger lifts
        case .shape:
            if let l = path.last, hypot(p.x - l.x, p.y - l.y) > 0.004 {
                path.append(p)
                InkTrail.shared.update(path)
            }
        default:
            break
        }
    }

    private func finish(now: Double) {
        switch mode {
        case .pending:
            let isTap = now - startTime < tapMaxDuration
            if isTap && isCorner(start) {
                Actions.perform(cfg.cornerTapAction)
                suppressUntil = now + 0.5
            } else if isTap && isTop(start) && direct && now - lastTopTap > doubleTapWindow {
                lastTopTap = now   // first tap of a double tap
                if let click = heldClick { replay(click) }
            } else if isTap && isTop(start) {
                lastTopTap = 0
                Actions.perform(cfg.topTapAction)
                HUD.shared.show(symbol: "playpause.fill", text: "Play / Pause")
                suppressUntil = now + 0.5
            } else if let click = heldClick {
                // Just an ordinary Cmd+click: replay it.
                replay(click)
            }
            // Other taps do nothing, and tap-to-click goes through normally.
        case .buttons:
            ButtonStrip.shared.hide()
            if let i = selected, i < cfg.topButtons.count {
                let b = cfg.topButtons[i]
                HUD.shared.show(symbol: b.icon ?? "checkmark", text: b.label)
                // Let the strip fade before e.g. a screenshot starts.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { Actions.perform(b.action) }
            }
            suppressUntil = now + 0.5
        case .shape:
            suppressUntil = now + 0.5
            if var t = teaching {
                // Teaching: save this drawing as an example of the shape instead of running anything.
                let xs = path.map(\.x), ys = path.map(\.y)
                let big = (xs.max()! - xs.min()!) * 1.6 > 0.12 || (ys.max()! - ys.min()!) > 0.12
                guard path.count >= 6, big else {
                    InkTrail.shared.end(label: "Too small — draw it bigger", success: false)
                    break
                }
                PersonalShapes.add(t.name, path)
                t.done += 1
                teaching = t
                InkTrail.shared.end(label: "Got it \(t.done)/\(PersonalShapes.perShape)", success: true)
                if t.done >= PersonalShapes.perShape {
                    teaching = nil
                    HUD.shared.show(symbol: "checkmark.seal.fill", text: "Learned \(t.label) ✓")
                } else {
                    HUD.shared.show(symbol: "graduationcap.fill", text: "Teach \(t.label): draw it again (\(t.done + 1)/\(PersonalShapes.perShape))", sticky: true)
                }
                break
            }
            guard let m = Shapes.recognize(path) else {
                InkTrail.shared.end(label: nil, success: false)
                break
            }
            Log.info(String(format: "Shape: %@ (score %.2f, margin %.2f)", m.name, m.score, m.margin))
            if m.score >= cfg.shapeMinScore, m.margin >= cfg.shapeMinMargin,
               let action = cfg.shapes[m.name], action != "none" {
                InkTrail.shared.end(label: "\(m.name.uppercased()) → \(Self.describe(action))", success: true)
                Actions.perform(action)
            } else {
                // Not sure → do nothing (no false positives).
                InkTrail.shared.end(label: "Not recognized", success: false)
            }
        case .volume, .brightness, .scrub:
            suppressUntil = now + 0.5
        case .voice:
            suppressUntil = now + 0.5
            AIAnalyzer.shared.endVoice()
        case .clipboard:
            suppressUntil = now + 0.5
            ClipboardPopup.shared.hide()
            if let i = selected, i < clipItems.count {
                ClipboardHistory.shared.paste(clipItems[i])
                HUD.shared.show(symbol: "doc.on.clipboard", text: "Pasted")
            }
        default:
            break
        }
    }

    private func replay(_ click: (type: UInt32, location: CGPoint)) {
        let right = click.type == CGEventType.rightMouseDown.rawValue
        let flags = CGEventSource.flagsState(.combinedSessionState)
        for type in right ? [CGEventType.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp] {
            let ev = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: click.location,
                             mouseButton: right ? .right : .left)
            ev?.flags = flags
            ev?.post(tap: .cgSessionEventTap)
        }
    }

    private func cancel() {
        if mode == .buttons { ButtonStrip.shared.hide() }
        if mode == .shape { InkTrail.shared.cancel() }
        if mode == .voice { AIAnalyzer.shared.cancelVoice() }
        if mode == .clipboard { ClipboardPopup.shared.hide() }
        if mode == .fidget { FidgetSpinner.shared.release() }
        selected = nil
        path = []
    }

    // MARK: fidget spinner

    private func centroid(_ touches: [Touch]) -> CGPoint {
        let n = Double(touches.count)
        return CGPoint(x: touches.reduce(0) { $0 + $1.x } / n, y: touches.reduce(0) { $0 + $1.y } / n)
    }

    /// 4+ fingers resting still for a moment → spinner appears.
    private func checkFidget(_ touches: [Touch], now: Double) {
        let c = centroid(touches)
        if let cand = fidgetCandidate, hypot((c.x - cand.center.x) * 1.6, c.y - cand.center.y) < 0.03 {
            if now - cand.time > 0.35 {
                mode = .fidget
                fidgetCandidate = nil
                fidgetAngles = angles(touches)
                lastFrameTime = now
                FidgetSpinner.shared.show()
                Log.info("Gesture: fidget spinner")
            }
        } else {
            fidgetCandidate = (now, c)   // moving (e.g. a 4-finger swipe) → start over
        }
    }

    private func angles(_ touches: [Touch]) -> [Int32: Double] {
        let c = centroid(touches)
        var out: [Int32: Double] = [:]
        for t in touches { out[t.id] = atan2(t.y - c.y, (t.x - c.x) * 1.6) }
        return out
    }

    /// Twisting the fingers turns the spinner.
    private func spinFidget(_ touches: [Touch], now: Double) {
        guard touches.count >= 2 else { fidgetAngles = [:]; return }
        let current = angles(touches)
        var sum = 0.0, n = 0.0
        for (id, a) in current {
            guard let prev = fidgetAngles[id] else { continue }
            var d = a - prev
            while d > .pi { d -= 2 * .pi }
            while d < -.pi { d += 2 * .pi }
            sum += d; n += 1
        }
        fidgetAngles = current
        if n > 0 {
            let dt = max(0.001, now - lastFrameTime)
            FidgetSpinner.shared.twist(sum / n * 180 / .pi * 2.5, dt: dt)
        }
    }

    static func describe(_ action: String) -> String {
        if action.hasPrefix("open:") { return String(action.dropFirst(5)) }
        if action.hasPrefix("keys:") { return String(action.dropFirst(5)) }
        if action.hasPrefix("openId:") {
            let id = String(action.dropFirst(7))
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                return url.deletingPathExtension().lastPathComponent
            }
            return id
        }
        return action
    }

    // MARK: cursor / click suppression (called from the event tap)

    func shouldSuppress(eventType: UInt32, location: CGPoint) -> Bool {
        let now = CACurrentMediaTime()
        let isDown = eventType == CGEventType.leftMouseDown.rawValue || eventType == CGEventType.rightMouseDown.rawValue
        let isUp = eventType == CGEventType.leftMouseUp.rawValue || eventType == CGEventType.rightMouseUp.rawValue
        if isUp && now < swallowUpUntil {
            swallowUpUntil = 0   // the up of a click we held back
            return true
        }
        guard enabled, cfg.suppressCursor, gestureKeyActive() else { return false }
        switch mode {
        case .pending where direct:
            guard isDown else { return false }   // cursor moves normally until a gesture starts
            // Hold clicks only where a tap might mean something; elsewhere it's a normal click.
            let tapZone = isCorner(start) || (isTop(start) && now - lastTopTap < doubleTapWindow)
            if tapZone && heldClick == nil {
                heldClick = (eventType, location)
                swallowUpUntil = now + 2
                return true
            }
            clickSeen = true
            return false
        case .pending:
            if isDown && heldClick == nil {
                // Hold it: it's either a tap gesture or a normal Cmd+click (replayed on lift).
                heldClick = (eventType, location)
                swallowUpUntil = now + 2
            }
            return true
        case .volume, .brightness, .buttons, .scrub, .shape, .voice, .clipboard, .fidget:
            return true
        case .idle:
            return CACurrentMediaTime() < suppressUntil
        case .waitLift, .passthrough:
            return false
        }
    }
}
