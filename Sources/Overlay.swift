import AppKit

/// Borderless, click-through floating panel that never steals focus.
final class OverlayPanel: NSPanel {
    init(size: NSSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .screenSaver
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func install(_ view: NSView) {
        let fx = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        fx.material = .hudWindow
        fx.blendingMode = .behindWindow
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 18
        fx.layer?.masksToBounds = true
        fx.autoresizingMask = [.width, .height]
        view.frame = fx.bounds
        view.autoresizingMask = [.width, .height]
        fx.addSubview(view)
        contentView = fx
    }

    static func activeScreen() -> NSScreen {
        let m = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(m, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    func fadeIn() {
        if !isVisible { alphaValue = 0 }
        orderFrontRegardless()
        // A new animation on alphaValue replaces any fade-out still running.
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.08
            animator().alphaValue = 1
        }
    }

    func fadeOut() {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            if self?.alphaValue == 0 { self?.orderOut(nil) }
        })
    }
}

private func symbol(_ name: String, size: CGFloat, color: NSColor = .white) -> NSImage? {
    let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
        .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
}

// MARK: - Level / message HUD (volume, brightness, scrub, shape result)

final class HUD {
    static let shared = HUD()
    private let panel = OverlayPanel(size: NSSize(width: 340, height: 60))
    private let view = HUDView()
    private var hideWork: DispatchWorkItem?

    private init() { panel.install(view) }

    func show(symbol: String, level: Double? = nil, text: String? = nil, sticky: Bool = false) {
        view.symbolName = symbol
        view.level = level
        view.text = text
        view.needsDisplay = true
        let vf = OverlayPanel.activeScreen().visibleFrame
        panel.setFrameOrigin(NSPoint(x: vf.midX - panel.frame.width / 2, y: vf.minY + 90))
        panel.fadeIn()
        hideWork?.cancel()
        guard !sticky else { return }   // stays until hide()
        let w = DispatchWorkItem { [weak self] in self?.panel.fadeOut() }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: w)
    }

    func hide() {
        hideWork?.cancel()
        panel.fadeOut()
    }
}

private final class HUDView: NSView {
    var symbolName = "speaker.wave.2.fill"
    var level: Double?
    var text: String?

    override func draw(_ dirtyRect: NSRect) {
        let b = bounds
        if let img = symbol(symbolName, size: 20) {
            let s = img.size
            img.draw(in: NSRect(x: 22 + (26 - s.width) / 2, y: (b.height - s.height) / 2, width: s.width, height: s.height))
        }
        if let level = level {
            let track = NSRect(x: 64, y: b.midY - 4, width: b.width - 88, height: 8)
            NSColor.white.withAlphaComponent(0.25).setFill()
            NSBezierPath(roundedRect: track, xRadius: 4, yRadius: 4).fill()
            var fill = track
            fill.size.width = max(8, track.width * CGFloat(min(1, max(0, level))))
            NSColor.white.setFill()
            NSBezierPath(roundedRect: fill, xRadius: 4, yRadius: 4).fill()
        } else if let text = text {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
                .foregroundColor: NSColor.white,
            ]
            let str = NSAttributedString(string: text, attributes: attrs)
            let sz = str.size()
            str.draw(at: NSPoint(x: 64, y: (b.height - sz.height) / 2))
        }
    }
}

// MARK: - Top-edge button strip

final class ButtonStrip {
    static let shared = ButtonStrip()
    private let itemW: CGFloat = 104, pad: CGFloat = 8, height: CGFloat = 92
    private var panel: OverlayPanel?
    private let view = StripView()

    var isVisible: Bool { panel?.isVisible == true && (panel?.alphaValue ?? 0) > 0 }

    func show(_ buttons: [ButtonSpec], selected: Int?) {
        let width = CGFloat(buttons.count) * itemW + pad * 2
        if panel == nil || panel!.frame.width != width {
            panel?.orderOut(nil)
            let p = OverlayPanel(size: NSSize(width: width, height: height))
            p.install(view)
            panel = p
        }
        view.buttons = buttons
        view.itemW = itemW
        view.pad = pad
        view.selected = selected
        view.needsDisplay = true
        let vf = OverlayPanel.activeScreen().visibleFrame
        panel!.setFrameOrigin(NSPoint(x: vf.midX - width / 2, y: vf.maxY - height - 14))
        panel!.fadeIn()
    }

    func select(_ i: Int?) {
        guard view.selected != i else { return }
        view.selected = i
        view.needsDisplay = true
    }

    func hide() { panel?.fadeOut() }
}

private final class StripView: NSView {
    var buttons: [ButtonSpec] = []
    var selected: Int?
    var itemW: CGFloat = 104
    var pad: CGFloat = 8

    override func draw(_ dirtyRect: NSRect) {
        for (i, b) in buttons.enumerated() {
            let r = NSRect(x: pad + CGFloat(i) * itemW + 3, y: pad, width: itemW - 6, height: bounds.height - pad * 2)
            if i == selected {
                NSColor.controlAccentColor.setFill()
                NSBezierPath(roundedRect: r, xRadius: 12, yRadius: 12).fill()
            }
            if let img = symbol(b.icon ?? "circle.fill", size: 24) {
                let s = img.size
                img.draw(in: NSRect(x: r.midX - s.width / 2, y: r.maxY - 14 - s.height, width: s.width, height: s.height))
            }
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            para.lineBreakMode = .byTruncatingTail
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor.white,
                .paragraphStyle: para,
            ]
            NSAttributedString(string: b.label, attributes: attrs)
                .draw(in: NSRect(x: r.minX + 4, y: r.minY + 10, width: r.width - 8, height: 16))
        }
    }
}

// MARK: - Live ink trail while drawing a shape

final class InkTrail {
    static let shared = InkTrail()
    private let size = NSSize(width: 320, height: 220)
    private lazy var panel: OverlayPanel = {
        let p = OverlayPanel(size: size)
        p.install(view)
        return p
    }()
    private let view = InkView()

    func begin() {
        view.points = []
        view.color = .white
        view.label = nil
        view.needsDisplay = true
        let vf = OverlayPanel.activeScreen().visibleFrame
        panel.setFrameOrigin(NSPoint(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2))
        panel.fadeIn()
    }

    func update(_ pts: [CGPoint]) {
        view.points = pts
        view.needsDisplay = true
    }

    /// Show the result (green = recognized, red = ignored) and fade out.
    func end(label: String?, success: Bool) {
        view.color = success ? .systemGreen : .systemRed
        view.label = label
        view.needsDisplay = true
        DispatchQueue.main.asyncAfter(deadline: .now() + (success ? 0.7 : 0.5)) { self.panel.fadeOut() }
    }

    func cancel() { panel.fadeOut() }
}

private final class InkView: NSView {
    var points: [CGPoint] = []   // trackpad-normalized (0...1)
    var color: NSColor = .white
    var label: String?

    override func draw(_ dirtyRect: NSRect) {
        let inset = bounds.insetBy(dx: 20, dy: 20)
        func map(_ p: CGPoint) -> NSPoint {
            NSPoint(x: inset.minX + p.x * inset.width, y: inset.minY + p.y * inset.height)
        }
        if points.count > 1 {
            let path = NSBezierPath()
            path.lineWidth = 5
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: map(points[0]))
            // Smooth the line through midpoints.
            for i in 1..<points.count {
                let a = map(points[i - 1]), b = map(points[i])
                path.curve(to: NSPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), controlPoint1: a, controlPoint2: a)
            }
            path.line(to: map(points.last!))
            color.setStroke()
            path.stroke()
        }
        if let label = label {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: color,
            ]
            let s = NSAttributedString(string: label, attributes: attrs)
            s.draw(at: NSPoint(x: bounds.midX - s.size().width / 2, y: 10))
        }
    }
}
