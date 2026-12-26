import Foundation
import CoreGraphics

/// Small $1-style unistroke recognizer (rotation-sensitive, ±35° tolerance)
/// plus a straight-line detector for swipes.
enum Shapes {
    private static let N = 64
    private static let size = 250.0
    private static let halfDiagonal = 0.5 * (2 * size * size).squareRoot()
    /// Trackpads are ~1.6x wider than tall; correct so a "circle" looks like one.
    private static let aspect = 1.6

    private struct Template { let name: String; let points: [CGPoint] }

    private static let templates: [Template] = buildTemplates()

    private static func buildTemplates() -> [Template] {
        var t: [Template] = []
        func add(_ name: String, _ v: [(Double, Double)]) {
            t.append(Template(name: name, points: normalize(v.map { CGPoint(x: $0.0, y: $0.1) })))
        }
        // Circles: 8 start points × 2 directions.
        for s in stride(from: 0.0, to: 360.0, by: 45.0) {
            for dir in [1.0, -1.0] {
                var pts: [(Double, Double)] = []
                for i in 0...48 {
                    let deg: Double = s + dir * Double(i) / 48.0 * 360.0
                    let a: Double = deg * Double.pi / 180.0
                    pts.append((cos(a), sin(a)))
                }
                add("circle", pts)
            }
        }
        let apex: (Double, Double) = (0.5, 1.0)
        let bl: (Double, Double) = (0.0, 0.0)
        let br: (Double, Double) = (1.0, 0.0)
        add("triangle", [apex, bl, br, apex])
        add("triangle", [apex, br, bl, apex])
        add("triangle", [bl, br, apex, bl])
        add("triangle", [bl, apex, br, bl])
        add("triangle", [br, bl, apex, br])
        add("triangle", [br, apex, bl, br])
        let tl: (Double, Double) = (0.0, 1.0)
        let tr: (Double, Double) = (1.0, 1.0)
        add("square", [tl, bl, br, tr, tl])
        add("square", [tl, tr, br, bl, tl])
        add("square", [tr, tl, bl, br, tr])
        add("square", [tr, br, bl, tl, tr])
        add("square", [bl, br, tr, tl, bl])
        add("square", [bl, tl, tr, br, bl])
        add("check", [(0.0, 0.45), (0.33, 0.0), (1.0, 1.0)])
        add("caret", [(0.0, 0.0), (0.5, 1.0), (1.0, 0.0)])
        add("z", [(0.0, 1.0), (1.0, 1.0), (0.0, 0.0), (1.0, 0.0)])

        // C: open arc, starting top-right, over the top, down the left, ending bottom-right.
        for (from, to) in [(45.0, 315.0), (60.0, 300.0), (30.0, 320.0)] {
            var pts: [(Double, Double)] = []
            for i in 0...40 {
                let deg: Double = from + (to - from) * Double(i) / 40.0
                let a: Double = deg * Double.pi / 180.0
                pts.append((cos(a), sin(a)))
            }
            add("c", pts)
        }
        // S: upper arc counter-clockwise from top-right to the middle, lower arc clockwise to bottom-left.
        for (start, end) in [(20.0, -160.0), (0.0, -180.0), (40.0, -140.0)] {
            var pts: [(Double, Double)] = []
            for i in 0...30 {
                let deg: Double = start + (270.0 - start) * Double(i) / 30.0
                let a: Double = deg * Double.pi / 180.0
                pts.append((0.5 * cos(a), 0.5 + 0.5 * sin(a)))
            }
            for i in 1...30 {
                let deg: Double = 90.0 + (end - 90.0) * Double(i) / 30.0
                let a: Double = deg * Double.pi / 180.0
                pts.append((0.5 * cos(a), -0.5 + 0.5 * sin(a)))
            }
            add("s", pts)
        }
        // W: down, up to a middle peak, down, up.
        add("w", [(0.0, 1.0), (0.25, 0.0), (0.5, 0.65), (0.75, 0.0), (1.0, 1.0)])
        add("w", [(0.0, 1.0), (0.2, 0.0), (0.5, 0.8), (0.8, 0.0), (1.0, 1.0)])

        // P: up the stem, round the bowl clockwise, back to the middle of the stem.
        func bowl(_ top: Double, _ mid: Double) -> [(Double, Double)] {
            var pts: [(Double, Double)] = []
            let cy = (top + mid) / 2, r = (top - mid) / 2
            for i in 0...20 {
                let a: Double = (90.0 - 180.0 * Double(i) / 20.0) * Double.pi / 180.0
                pts.append((0.15 + 0.85 * cos(a), cy + r * sin(a)))
            }
            return [(0.0, top)] + pts + [(0.0, mid)]
        }
        add("p", [(0.0, 0.0)] + bowl(1.0, 0.45))
        add("p", [(0.0, 0.0)] + bowl(1.0, 0.55))
        // P drawn stem-down first, then back up and round the bowl.
        add("p", [(0.0, 1.0), (0.0, 0.0), (0.0, 0.98)] + bowl(1.0, 0.5))

        // Small a: bowl counter-clockwise from the top-right, then straight down the right side.
        for (startDeg, tail) in [(40.0, 0.0), (60.0, 0.0), (40.0, -0.12)] {
            var pts: [(Double, Double)] = []
            for i in 0...36 {
                let a: Double = (startDeg + 360.0 * Double(i) / 36.0) * Double.pi / 180.0
                pts.append((0.5 + 0.5 * cos(a), 0.5 + 0.5 * sin(a)))
            }
            let x = pts.last!.0
            pts.append((x, 0.0))
            if tail != 0 { pts.append((x + 0.12, 0.05)) }
            add("a", pts)
        }
        return t
    }

    struct Match {
        let name: String
        let score: Double   // 0...1, how close to the template
        let margin: Double  // how much better than the best *other* shape
    }

    /// Shapes whose stroke must end near where it started, and ones that must not.
    private static let closedShapes: Set<String> = ["circle", "triangle", "square"]
    private static let openShapes: Set<String> = ["c", "s", "z", "check", "caret", "w", "p", "a"]
    /// Sharp corners each shape may have (curves have none).
    private static let allowedCorners: [String: ClosedRange<Int>] = [
        "circle": 0...1, "c": 0...1, "s": 0...1,
        "triangle": 2...3, "square": 3...5, "z": 2...2, "check": 1...1, "caret": 1...1,
        "w": 3...4, "p": 2...3, "a": 1...2,
    ]

    /// Total turning of the stroke in degrees: (net signed turn, total absolute turn).
    private static func turning(_ pts: [CGPoint]) -> (net: Double, total: Double) {
        let p = resample(pts)
        var net = 0.0, total = 0.0
        var prev: Double?
        for i in stride(from: 2, to: p.count, by: 2) {
            let a = atan2(p[i].y - p[i - 2].y, p[i].x - p[i - 2].x)
            if let pa = prev {
                var d = a - pa
                while d > .pi { d -= 2 * .pi }
                while d < -.pi { d += 2 * .pi }
                net += d
                total += abs(d)
            }
            prev = a
        }
        return (abs(net) * 180 / .pi, total * 180 / .pi)
    }

    /// Does the stroke's total turning fit the shape?
    private static func turningFits(_ name: String, net: Double, total: Double) -> Bool {
        switch name {
        case "circle": return (270...450).contains(net) && total < 560
        case "c": return (160...335).contains(net) && total < 420
        case "s": return net < 150 && total > 230 && total < 640
        case "triangle": return (170...330).contains(net) && total < 450
        case "w": return (90...230).contains(net) && total > 350
        case "p": return (60...490).contains(net)
        case "a": return (330...600).contains(net)
        default: return true
        }
    }

    /// Counts sharp turns in the stroke (local maxima of turning angle above ~60°).
    private static func cornerCount(_ pts: [CGPoint]) -> Int {
        let p = resample(pts)
        let k = 4
        var angles = [Double](repeating: 0, count: p.count)
        for i in k..<(p.count - k) {
            let v1 = CGPoint(x: p[i].x - p[i - k].x, y: p[i].y - p[i - k].y)
            let v2 = CGPoint(x: p[i + k].x - p[i].x, y: p[i + k].y - p[i].y)
            let l1 = hypot(v1.x, v1.y), l2 = hypot(v2.x, v2.y)
            guard l1 > 1e-6, l2 > 1e-6 else { continue }
            let c = max(-1, min(1, (v1.x * v2.x + v1.y * v2.y) / (l1 * l2)))
            angles[i] = acos(c) * 180 / .pi
        }
        var count = 0, i = k
        while i < p.count - k {
            if angles[i] > 60 {
                // Take the peak of this turn, then skip past it.
                var j = i
                while j + 1 < p.count - k && angles[j + 1] > 60 { j += 1 }
                count += 1
                i = j + k
            } else {
                i += 1
            }
        }
        return count
    }

    /// Returns the best match, or nil if the drawing is too small / too short.
    static func recognize(_ raw: [CGPoint]) -> Match? {
        guard raw.count >= 6 else { return nil }
        let pts = smooth(raw.map { CGPoint(x: $0.x * aspect, y: $0.y) })
        let bb = bounds(pts)
        guard max(bb.width, bb.height) > 0.12 else { return nil }

        // Straight swipe = no point strays far from the start→end line.
        let a = pts.first!, b = pts.last!
        let chord = dist(a, b)
        var maxDev = 0.0
        for p in pts {
            let cross: Double = (b.x - a.x) * (a.y - p.y) - (a.x - p.x) * (b.y - a.y)
            maxDev = max(maxDev, abs(cross) / max(chord, 1e-6))
        }
        if chord > 0.12 && maxDev / chord < 0.17 {
            let dx = pts.last!.x - pts.first!.x, dy = pts.last!.y - pts.first!.y
            if abs(dx) > abs(dy) { return Match(name: dx > 0 ? "swipeRight" : "swipeLeft", score: 1, margin: 1) }
            return Match(name: dy > 0 ? "swipeUp" : "swipeDown", score: 1, margin: 1)
        }

        // How far apart the stroke's ends are, relative to its size.
        let gap = dist(a, b) / max(bb.width, bb.height)
        let corners = cornerCount(pts)
        let turn = turning(pts)
        let candidate = normalize(pts)
        var bestPerName: [String: Double] = [:]
        for t in templates {
            if closedShapes.contains(t.name) && gap > 0.35 { continue }
            if openShapes.contains(t.name) && gap < 0.25 { continue }
            if let ok = allowedCorners[t.name], !ok.contains(corners) { continue }
            if !turningFits(t.name, net: turn.net, total: turn.total) { continue }
            let d = distanceAtBestAngle(candidate, t.points, -30 * .pi / 180, 30 * .pi / 180, 2 * .pi / 180)
            bestPerName[t.name] = min(bestPerName[t.name] ?? .infinity, d)
        }
        let ranked = bestPerName.sorted { $0.value < $1.value }
        guard let first = ranked.first else { return nil }
        let s1 = 1 - first.value / halfDiagonal
        let s2 = ranked.count > 1 ? 1 - ranked[1].value / halfDiagonal : 0
        return Match(name: first.key, score: s1, margin: s1 - s2)
    }

    /// Moving-average smoothing to take the jitter out of a finger stroke.
    private static func smooth(_ p: [CGPoint]) -> [CGPoint] {
        guard p.count > 4 else { return p }
        var out = p
        for i in 1..<(p.count - 1) {
            let lo = max(0, i - 2), hi = min(p.count - 1, i + 2)
            var x = 0.0, y = 0.0
            for j in lo...hi { x += p[j].x; y += p[j].y }
            let n = Double(hi - lo + 1)
            out[i] = CGPoint(x: x / n, y: y / n)
        }
        return out
    }

    // MARK: geometry helpers

    private static func dist(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }

    private static func pathLength(_ p: [CGPoint]) -> Double {
        zip(p, p.dropFirst()).reduce(0) { $0 + dist($1.0, $1.1) }
    }

    private static func bounds(_ p: [CGPoint]) -> CGRect {
        let xs = p.map(\.x), ys = p.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    private static func resample(_ input: [CGPoint]) -> [CGPoint] {
        let interval = pathLength(input) / Double(N - 1)
        guard interval > 0 else { return Array(repeating: input[0], count: N) }
        var src = input, out = [src[0]], acc = 0.0, i = 1
        while i < src.count {
            let d = dist(src[i - 1], src[i])
            if acc + d >= interval, d > 0 {
                let t = (interval - acc) / d
                let q = CGPoint(x: src[i - 1].x + t * (src[i].x - src[i - 1].x),
                                y: src[i - 1].y + t * (src[i].y - src[i - 1].y))
                out.append(q)
                src.insert(q, at: i)
                acc = 0
            } else {
                acc += d
            }
            i += 1
        }
        while out.count < N { out.append(src.last!) }
        return Array(out.prefix(N))
    }

    private static func normalize(_ input: [CGPoint]) -> [CGPoint] {
        let r = resample(input)
        let bb = bounds(r)
        // Scale to a square box (non-uniform, as in $1).
        let w = max(bb.width, 1e-6), h = max(bb.height, 1e-6)
        let sx = size / w, sy = size / h
        let scaled = r.map { CGPoint(x: ($0.x - bb.minX) * sx, y: ($0.y - bb.minY) * sy) }
        let cx = scaled.reduce(0) { $0 + $1.x } / Double(N)
        let cy = scaled.reduce(0) { $0 + $1.y } / Double(N)
        return scaled.map { CGPoint(x: $0.x - cx, y: $0.y - cy) }
    }

    private static func rotate(_ p: [CGPoint], _ a: Double) -> [CGPoint] {
        let c = cos(a), s = sin(a)
        return p.map { CGPoint(x: $0.x * c - $0.y * s, y: $0.x * s + $0.y * c) }
    }

    private static func pathDistance(_ a: [CGPoint], _ b: [CGPoint]) -> Double {
        zip(a, b).reduce(0) { $0 + dist($1.0, $1.1) } / Double(a.count)
    }

    private static func distanceAtBestAngle(_ pts: [CGPoint], _ t: [CGPoint], _ from: Double, _ to: Double, _ eps: Double) -> Double {
        let phi = 0.5 * (-1 + 5.0.squareRoot())
        var a = from, b = to
        var x1 = phi * a + (1 - phi) * b, f1 = pathDistance(rotate(pts, x1), t)
        var x2 = (1 - phi) * a + phi * b, f2 = pathDistance(rotate(pts, x2), t)
        while abs(b - a) > eps {
            if f1 < f2 {
                b = x2; x2 = x1; f2 = f1
                x1 = phi * a + (1 - phi) * b; f1 = pathDistance(rotate(pts, x1), t)
            } else {
                a = x1; x1 = x2; f1 = f2
                x2 = (1 - phi) * a + phi * b; f2 = pathDistance(rotate(pts, x2), t)
            }
        }
        return min(f1, f2)
    }
}
