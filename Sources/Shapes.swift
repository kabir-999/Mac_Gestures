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
    /// Shapes the user taught in their own handwriting (raw strokes, normalized on load).
    private static var personal: [Template] = []

    /// Replace the user's taught shapes. Points are raw trackpad coordinates (0...1).
    static func setPersonal(_ items: [(name: String, points: [CGPoint])]) {
        personal = items.compactMap { item in
            guard item.points.count >= 6 else { return nil }
            let pts = smooth(item.points.map { CGPoint(x: $0.x * aspect, y: $0.y) })
            return Template(name: item.name, points: normalize(pts))
        }
    }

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

        // Helper: points along an (elliptical) arc, angles in degrees.
        func arc(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double,
                 _ from: Double, _ to: Double, _ n: Int = 24) -> [(Double, Double)] {
            var out: [(Double, Double)] = []
            for i in 0...n {
                let a: Double = (from + (to - from) * Double(i) / Double(n)) * Double.pi / 180.0
                out.append((cx + rx * cos(a), cy + ry * sin(a)))
            }
            return out
        }
        func mirrorX(_ v: [(Double, Double)]) -> [(Double, Double)] { v.map { (1.0 - $0.0, $0.1) } }

        // Envelope: rectangle, then a V inside, in one stroke (either direction round the box).
        add("envelope", [(0, 1), (1, 1), (1, 0), (0, 0), (0, 1), (0.5, 0.45), (1, 1)])
        add("envelope", [(0, 1), (0, 0), (1, 0), (1, 1), (0, 1), (0.5, 0.45), (1, 1)])
        add("envelope", [(1, 1), (0, 1), (0, 0), (1, 0), (1, 1), (0.5, 0.45), (0, 1)])

        // Curly braces { and }.
        let brace: [(Double, Double)] = arc(0.85, 0.85, 0.35, 0.15, 90, 180, 8)
            + [(0.5, 0.6)] + arc(0.25, 0.6, 0.25, 0.1, 0, -90, 6)
            + arc(0.25, 0.4, 0.25, 0.1, 90, 0, 6) + [(0.5, 0.15)] + arc(0.85, 0.15, 0.35, 0.15, 180, 270, 8)
        add("brace", brace)
        add("brace", mirrorX(brace))

        // Crescent moon: big outer arc, then a smaller inner arc back to the start (closed, two tips).
        let outer = arc(0.5, 0.5, 0.5, 0.5, 80, 280, 30)
        let inner = arc(0.85, 0.5, 0.558, 0.558, 242, 118, 20)
        let moon = outer + inner
        add("moon", moon)
        add("moon", Array(moon.reversed()))
        add("moon", mirrorX(moon))
        add("moon", mirrorX(Array(moon.reversed())))

        // Five-point star, drawn in one stroke.
        for startIdx in 0..<5 {
            var star: [(Double, Double)] = []
            for k in 0...5 {
                let idx = (startIdx + k * 2) % 5
                let a: Double = (90.0 + 72.0 * Double(idx)) * Double.pi / 180.0
                star.append((0.5 + 0.5 * cos(a), 0.5 + 0.5 * sin(a)))
            }
            add("star", star)
            add("star", mirrorX(star))
        }

        // Digits (1 is a straight line down, handled as "swipeDown").
        add("2", arc(0.5, 0.7, 0.5, 0.3, 160, -30, 16) + [(0.0, 0.0), (1.0, 0.0)])
        add("2", arc(0.5, 0.72, 0.45, 0.28, 170, -20, 16) + [(0.05, 0.0), (1.0, 0.05)])
        add("3", arc(0.45, 0.75, 0.45, 0.25, 150, -90, 16) + arc(0.45, 0.25, 0.5, 0.25, 90, -150, 16))
        add("4", [(0.65, 1.0), (0.0, 0.35), (1.0, 0.35)])
        add("5", [(0.95, 1.0), (0.15, 1.0), (0.1, 0.58)] + arc(0.45, 0.32, 0.45, 0.3, 150, -150, 16))
        add("5", [(0.1, 1.0), (0.1, 0.58)] + arc(0.45, 0.32, 0.45, 0.3, 150, -150, 16))
        add("6", [(0.85, 1.0), (0.45, 0.9), (0.2, 0.65)] + arc(0.5, 0.3, 0.32, 0.3, 180, 530, 24))
        add("7", [(0.0, 1.0), (1.0, 1.0), (0.35, 0.0)])
        add("7", [(0.0, 1.0), (1.0, 1.0), (0.5, 0.0)])
        add("8", arc(0.5, 0.75, 0.4, 0.25, 30, 270, 16) + arc(0.5, 0.25, 0.45, 0.25, 90, -270, 24)
            + arc(0.5, 0.75, 0.4, 0.25, 270, 390, 8))
        add("9", arc(0.45, 0.72, 0.45, 0.28, 20, 380, 24) + [(0.88, 0.0)])
        add("9", arc(0.45, 0.75, 0.45, 0.25, 0, 360, 24) + [(0.9, 0.0)])

        // D: stem, then a bowl back to the start (either direction).
        add("d", [(0.0, 1.0), (0.0, 0.0)] + arc(0.0, 0.5, 0.9, 0.5, -90, 90, 20))
        add("d", [(0.0, 0.0), (0.0, 1.0)] + arc(0.0, 0.5, 0.9, 0.5, 90, -90, 20))
        // L: down, then right.
        add("l", [(0.0, 1.0), (0.0, 0.0), (0.7, 0.0)])
        add("l", [(0.0, 1.0), (0.0, 0.0), (1.0, 0.0)])
        // B: stem (down then back up, or just up), then two bumps.
        let bumps = arc(0.0, 0.75, 0.75, 0.25, 90, -90, 12) + arc(0.0, 0.25, 0.9, 0.25, 90, -90, 12)
        add("b", [(0.0, 1.0), (0.0, 0.0), (0.0, 1.0)] + bumps)
        add("b", [(0.0, 0.0), (0.0, 1.0)] + bumps)
        return t
    }

    struct Match {
        let name: String
        let score: Double   // 0...1, how close to the template
        let margin: Double  // how much better than the best *other* shape
    }

    /// Shapes whose stroke must end near where it started, and ones that must not.
    private static let closedShapes: Set<String> = ["circle", "triangle", "square", "moon", "star", "8", "d"]
    private static let openShapes: Set<String> = ["c", "s", "z", "check", "caret", "w", "p", "a",
                                                   "envelope", "brace", "2", "3", "4", "5", "6", "7", "9", "l"]
    /// Sharp corners each shape may have (curves have none).
    private static let allowedCorners: [String: ClosedRange<Int>] = [
        "circle": 0...0, "c": 0...1, "s": 0...1,
        "triangle": 2...3, "square": 3...5, "z": 2...2, "check": 1...1, "caret": 1...1,
        "w": 3...4, "p": 2...3, "a": 1...2,
        "moon": 1...2, "star": 3...5, "envelope": 4...6, "brace": 1...3,
        "2": 1...2, "3": 1...3, "4": 0...2, "5": 1...3, "6": 0...1, "7": 1...2, "8": 2...5, "9": 1...2,
        "d": 1...2, "l": 0...1, "b": 3...6,
    ]

    /// Total turning of the stroke in degrees: (net signed turn, total absolute turn).
    static func turning(_ pts: [CGPoint]) -> (net: Double, total: Double) {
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

    /// How many degrees the stroke's turning falls outside what the shape usually has (0 = fits).
    private static func turningExcess(_ name: String, net: Double, total: Double) -> Double {
        // Net turning is reliable; total turning grows with wobble, so it only counts a third.
        func out(_ v: Double, _ lo: Double, _ hi: Double) -> Double { v < lo ? lo - v : (v > hi ? v - hi : 0) }
        func outT(_ v: Double, _ lo: Double, _ hi: Double) -> Double { out(v, lo, hi) / 3 }
        switch name {
        case "circle": return out(net, 270, 450) + outT(total, 0, 560)
        case "c": return out(net, 160, 335) + outT(total, 0, 420)
        case "s": return out(net, 0, 150) + outT(total, 230, 900)
        case "triangle": return out(net, 170, 330) + outT(total, 0, 450)
        case "w": return out(net, 90, 230) + outT(total, 350, 9999)
        case "p": return out(net, 60, 490)
        case "a": return out(net, 330, 600)
        case "moon": return out(net, 170, 280) + outT(total, 330, 520)
        case "star": return out(net, 500, 660)
        case "envelope": return out(net, 260, 560) + outT(total, 450, 640)
        case "brace": return out(net, 110, 230) + outT(total, 370, 580)
        case "2": return out(net, 0, 100) + outT(total, 310, 430)
        case "3": return out(net, 180, 300) + outT(total, 460, 580)
        case "4": return out(net, 110, 175) + outT(total, 0, 240)
        case "l": return out(net, 50, 112) + outT(total, 0, 190)
        case "d": return out(net, 220, 300) + outT(total, 0, 330)
        case "5": return out(net, 0, 160) + outT(total, 290, 490)
        case "6": return out(net, 350, 460) + outT(total, 370, 480)
        case "7": return out(net, 80, 160) + outT(total, 0, 220)
        case "8": return out(net, 0, 120) + outT(total, 560, 680)
        case "9": return out(net, 90, 530) + outT(total, 390, 540)
        default: return 0
        }
    }

    /// Counts sharp turns in the stroke (local maxima of turning angle above ~60°).
    static func cornerCount(_ pts: [CGPoint]) -> Int {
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
        if chord > 0.22 && maxDev / chord < 0.17 {
            let dx = pts.last!.x - pts.first!.x, dy = pts.last!.y - pts.first!.y
            if abs(dx) > abs(dy) { return Match(name: dx > 0 ? "swipeRight" : "swipeLeft", score: 1, margin: 1) }
            return Match(name: dy > 0 ? "swipeUp" : "swipeDown", score: 1, margin: 1)
        }

        // How far apart the stroke's ends are, relative to its size.
        let gap = dist(a, b) / max(bb.width, bb.height)
        let corners = cornerCount(pts)
        let turn = turning(pts)
        let candidate = normalize(pts)

        /// Built-in rules are soft: breaking one costs points instead of ruling the shape out,
        /// so wobbly lines, extra "corners" or rounded corners still match.
        func penalty(_ name: String) -> Double {
            var p = 0.0
            if closedShapes.contains(name) && gap > 0.35 { p += 0.05 + 0.15 * min(1, (gap - 0.35) / 0.4) }
            if openShapes.contains(name) && gap < 0.25 { p += 0.05 + 0.15 * min(1, (0.25 - gap) / 0.25) }
            if let ok = allowedCorners[name], !ok.contains(corners) {
                let off = corners < ok.lowerBound ? ok.lowerBound - corners : corners - ok.upperBound
                p += 0.08 * Double(off)
            }
            p += 0.035 * turningExcess(name, net: turn.net, total: turn.total) / 45
            return p
        }

        var bestPerName: [String: Double] = [:]   // best score (0...1) for each shape
        func consider(_ t: Template, rules: Bool) {
            let d = elasticDistance(candidate, t.points)
            // Your own taught examples get a small bonus: they win over look-alike built-in shapes.
            let score = 1 - d / halfDiagonal - (rules ? penalty(t.name) : -0.03)
            bestPerName[t.name] = max(bestPerName[t.name] ?? -.infinity, score)
        }
        for t in templates { consider(t, rules: true) }
        for t in personal { consider(t, rules: false) }   // your own handwriting is the rule

        let ranked = bestPerName.sorted { $0.value > $1.value }
        guard let first = ranked.first else { return nil }
        let s1 = first.value
        let s2 = ranked.count > 1 ? ranked[1].value : 0
        return Match(name: first.key, score: s1, margin: s1 - s2)
    }

    /// Distance after the best rotation (±30°), using dynamic time warping so the stroke can
    /// stretch or squash along its length (lopsided letters, long tails, uneven speed).
    private static func elasticDistance(_ pts: [CGPoint], _ t: [CGPoint]) -> Double {
        var bestAngle = 0.0
        let d1 = distanceAtBestAngle(pts, t, -30 * .pi / 180, 30 * .pi / 180, 2 * .pi / 180, bestAngle: &bestAngle)
        let d2 = dtw(rotate(pts, bestAngle), t, band: 8)
        return min(d1, d2 * 1.25)   // DTW is more forgiving, so it counts a little less
    }

    private static func dtw(_ a: [CGPoint], _ b: [CGPoint], band: Int) -> Double {
        let n = a.count, m = b.count
        var cost = [Double](repeating: .infinity, count: (n + 1) * (m + 1))
        var steps = [Double](repeating: 0, count: (n + 1) * (m + 1))
        cost[0] = 0
        for i in 1...n {
            let lo = max(1, i - band), hi = min(m, i + band)
            if lo > hi { continue }
            for j in lo...hi {
                let c = dist(a[i - 1], b[j - 1])
                let k = i * (m + 1) + j
                let diag = (i - 1) * (m + 1) + (j - 1), up = (i - 1) * (m + 1) + j, left = i * (m + 1) + (j - 1)
                var best = diag
                if cost[up] < cost[best] { best = up }
                if cost[left] < cost[best] { best = left }
                cost[k] = cost[best] + c
                steps[k] = steps[best] + 1
            }
        }
        let end = n * (m + 1) + m
        return steps[end] > 0 ? cost[end] / steps[end] : .infinity
    }

    /// Moving-average smoothing to take the jitter out of a finger stroke.
    static func smooth(_ p: [CGPoint]) -> [CGPoint] {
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

    private static func distanceAtBestAngle(_ pts: [CGPoint], _ t: [CGPoint], _ from: Double, _ to: Double, _ eps: Double,
                                            bestAngle: inout Double) -> Double {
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
        bestAngle = f1 < f2 ? x1 : x2
        return min(f1, f2)
    }
}
