import CoreGraphics
import Foundation

// The same algorithm as web/engine.js. ParityTests runs both and compares them; change them together.

typealias Matrix = CGAffineTransform

enum Segment: Equatable, Sendable {
    case move(CGPoint), line(CGPoint), curve(CGPoint, CGPoint, CGPoint), close

    func applying(_ m: Matrix) -> Segment {
        switch self {
        case .move(let p): .move(p.applying(m))
        case .line(let p): .line(p.applying(m))
        case .curve(let a, let b, let p): .curve(a.applying(m), b.applying(m), p.applying(m))
        case .close: .close
        }
    }
}

/// What moves: one value per track, one geometry per part.
struct Pose: Sendable {
    var vals: [Double?]
    var geo: [[OmniIconData.Sub]]
}

struct PaintOp: Sendable {
    enum Mode: Sendable { case fill, stroke }
    enum Paint: Sendable { case color, accent, fill }
    var part: String
    var path: [Segment]
    var clip: (path: [Segment], part: String?)?
    var erase = false
    var mode = Mode.fill
    var paint = Paint.color
    var alpha: Double
    var width = 0.0
    var t0 = 0.0, t1 = 1.0
    /// Fill opacity is driven by a track (animated SVG only).
    var tracked = false
    /// Drawn in the space of the pen; see `Engine.nib`.
    var nib = false
    /// The wedges on the ends of a line.
    var ends = false

    var isDashed: Bool { mode == .stroke && t1 - t0 < 0.999 && alpha > 0 }
}

enum Engine {
    static let grid = 24.0, baseStroke = 1.5

    // MARK: Easing

    static func bezier(_ c: [Double], _ x: Double) -> Double {
        if x >= 1 { return 1 }
        if x <= 0 || c.isEmpty { return 0 } // an empty curve holds, then jumps
        func f(_ a: Double, _ b: Double, _ t: Double) -> Double { ((1 - 3 * b + 3 * a) * t + (3 * b - 6 * a)) * t * t + 3 * a * t }
        var lo = 0.0, hi = 1.0, t = x
        for _ in 0..<40 { t = (lo + hi) / 2; if f(c[0], c[2], t) < x { lo = t } else { hi = t } }
        return f(c[1], c[3], t)
    }

    static func ease(_ name: String) -> [Double] { OmniLibrary.shared.eases[name] ?? [0, 0, 1, 1] }

    static func value(_ keys: [(ms: Double, value: Double, ease: String)], at t: Double) -> Double {
        guard let first = keys.first, let last = keys.last else { return 0 }
        if t <= first.ms { return first.value }
        for i in 1..<max(keys.count, 1) where t < keys[i].ms {
            let a = keys[i - 1], b = keys[i]
            return a.value + (b.value - a.value) * bezier(ease(b.ease), (t - a.ms) / (b.ms - a.ms))
        }
        return last.value
    }

    // MARK: Poses

    static func rest(_ icon: OmniIconData, state: Int = 0) -> Pose {
        Pose(vals: icon.tracks.map { $0.v?[state] }, geo: icon.parts.map { $0.gs?[state] ?? $0.g ?? [] })
    }

    static func amplify(_ t: OmniIconData.Track, _ v: Double, _ intensity: Double) -> Double {
        t.fix != nil || !(t.k.isTransform || t.k.isBend) ? v : t.k.rest + (v - t.k.rest) * intensity
    }

    /// A morph set may have a gesture of its own, which performs without leaving its state.
    static func gesture(_ icon: OmniIconData, state: Int = 0, at ms: Double, intensity: Double = 1) -> Pose {
        var pose = rest(icon, state: state)
        guard icon.states == nil || icon.solo != nil, ms > 0, ms < icon.playDuration else { return pose }
        pose.vals = icon.tracks.indices.map { i in
            let t = icon.tracks[i]
            if icon.states != nil, t.g == nil { return pose.vals[i] }
            return t.t.map { keys in amplify(t, value(keys.map { ($0.ms, $0.value, $0.ease) }, at: ms), intensity) }
        }
        return pose
    }

    /// How long the change of state itself takes; a flourish may play on after it.
    static func morphSpan(_ icon: OmniIconData) -> Double { icon.tracks.map { $0.w?.end ?? 0 }.max() ?? 0 }

    /// Interruptible: `from` can be any pose, including one captured mid-flight.
    /// Tracks with keyframes are flourishes: they perform during every change and take over smoothly from the pose they find.
    static func transition(_ icon: OmniIconData, from: Pose, to state: Int, at ms: Double, backward: Bool, intensity: Double = 1) -> Pose {
        let target = rest(icon, state: state), span = morphSpan(icon)
        func progress(_ w: OmniIconData.Window) -> Double {
            let (a, b) = backward ? (span - w.end, span - w.start) : (w.start, w.end)
            return bezier(ease(w.ease), (ms - a) / (b - a))
        }
        let whole = OmniIconData.Window(start: 0, end: span, ease: "io")
        return Pose(
            vals: icon.tracks.indices.map { i in
                let t = icon.tracks[i]
                if let keys = t.t {
                    return (t.g != nil ? t.k.rest : amplify(t, value(keys.map { ($0.ms, $0.value, $0.ease) }, at: ms), intensity)) + ((from.vals[i] ?? t.k.rest) - t.k.rest) * max(0, 1 - ms / 140)
                }
                guard let a = from.vals[i], var b = target.vals[i], let w = icon.tracks[i].w else { return nil }
                // Turn the short way round: 270 to 0 is a quarter turn, not three.
                if icon.tracks[i].k == .rot { b -= 360 * ((b - a) / 360 + 0.5).rounded(.down) }
                return a + (b - a) * progress(w)
            },
            geo: icon.parts.indices.map { i in
                let part = icon.parts[i]
                guard part.gs != nil else { return part.g ?? [] }
                let w = icon.tracks.last { $0.k == .d && $0.p.contains(part.id) }?.w ?? whole
                return blend(from.geo[i], target.geo[i], progress(w))
            }
        )
    }

    private static func blend(_ a: [OmniIconData.Sub], _ b: [OmniIconData.Sub], _ t: Double) -> [OmniIconData.Sub] {
        func mix(_ x: [Double], _ y: [Double]) -> [Double] { zip(x, y).map { $0 + ($1 - $0) * t } }
        return zip(a, b).map { s, e in
            var out = s
            if let d = s.dot, let f = e.dot { out.dot = mix(d, f) }
            if let v = s.v, let w = e.v { out.v = zip(v, w).map(mix) }
            if let m = s.m, let n = e.m { out.m = zip(m, n).map(mix) }
            if s.t != nil || e.t != nil { out.t = mix(s.t ?? [0, 0], e.t ?? [0, 0]) }
            if s.e != nil || e.e != nil { out.e = mix(s.e ?? [1, 1], e.e ?? [1, 1]) }
            return out
        }
    }

    // MARK: Corners

    private struct Corner { let a, c1, c2, b: CGPoint }

    /// `own` means nothing else rounds these two edges, so the corner may use all of them.
    private static func corner(_ p: [Double], _ prev: CGPoint, _ next: CGPoint, _ cfg: OmniConfig, _ keep: Bool, _ turn: Double, own: Bool = false) -> Corner? {
        let o = CGPoint(x: p[0], y: p[1])
        let flat = keep ? Corner(a: o, c1: o, c2: o, b: o) : nil
        var ax = prev.x - p[0], ay = prev.y - p[1], bx = next.x - p[0], by = next.y - p[1]
        let d1 = hypot(ax, ay), d2 = hypot(bx, by)
        if d1 < 1e-6 || d2 < 1e-6 { return flat }
        ax /= d1; ay /= d1; bx /= d2; by /= d2
        let theta = acos(max(-1, min(1, ax * bx + ay * by)))
        if theta < 0.02 || theta > .pi - 0.02 { return flat }
        var r = p[2] * cfg.roundness * (1 - 0.8 * cfg.serif)
        if cfg.balance != 0 {
            // Which diagonal a corner is on is judged on screen, so a shape that spins onto itself lands on the drawing it left.
            let ux = -(ax + bx), uy = -(ay + by), h = hypot(ux, uy), l = h == 0 ? 1 : h, c = cos(turn), s = sin(turn)
            let ox = c * ux - s * uy, oy = s * ux + c * uy
            let k = cfg.balance * 2 * (ox / l) * (oy / l)
            r *= 1 + k * (k > 0 ? 0.9 : 1)
        }
        if r < 0.001 { return flat }
        // Acute corners may use less of their edges, so a play triangle stays a triangle however round it gets.
        let open = max(0, min(1, (theta - .pi / 3) / (.pi / 6)))
        let tangent = tan(theta / 2), lim = min(d1, d2) * (own ? 1 : 0.27 + 0.23 * open)
        let t = min(r / tangent, lim), rr = t * tangent
        let h0 = 4.0 / 3 * tan((.pi - theta) / 4) * rr
        let d = min(t * (1 + 0.6 * cfg.smoothing * (1 - cfg.cut)), lim)
        let q = d - min((d - t + 0.75 * h0) / 0.75, d)
        let a = CGPoint(x: p[0] + ax * d, y: p[1] + ay * d), b = CGPoint(x: p[0] + bx * d, y: p[1] + by * d)
        return Corner(a: a, c1: mix(CGPoint(x: p[0] + ax * q, y: p[1] + ay * q), mix(a, b, 1.0 / 3), cfg.cut),
                      c2: mix(CGPoint(x: p[0] + bx * q, y: p[1] + by * q), mix(a, b, 2.0 / 3), cfg.cut), b: b)
    }

    // MARK: The mono axis

    // `m` is a second master of the drawing, made by tools/mono.py. Both are cut into the same pieces, traced, and mixed point by point.
    private static func tight(_ r: Double) -> Double { min(r, 0.45 + 0.4 * r) }

    /// How far the drawing is scaled to fill the shared cell.
    static func cell(_ icon: OmniIconData, _ cfg: OmniConfig) -> CGSize {
        guard cfg.mono != 0, let c = icon.cell else { return CGSize(width: 1, height: 1) }
        return CGSize(width: lerp(1, c[0], cfg.mono), height: lerp(1, c[1], cfg.mono))
    }

    static func matrix(_ cell: CGSize) -> Matrix { about(Matrix(scaleX: cell.width, y: cell.height), 12, 12) }

    private static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
    private static func mix(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint { CGPoint(x: lerp(a.x, b.x, t), y: lerp(a.y, b.y, t)) }

    private static func masters(_ v: [[Double]], _ m: [[Double]], _ held: [Double]?, cap: Double) -> ([[Double]], [[Double]]) {
        var a: [[Double]] = [], b: [[Double]] = [], pen = CGPoint.zero
        for (v, m) in zip(v, m) {
            if v.count == 3 { a.append(v); b.append(m); pen = tail(v); continue }
            var c = [pen, CGPoint(x: v[0], y: v[1]), CGPoint(x: v[2], y: v[3]), CGPoint(x: v[4], y: v[5])], t0 = 0.0
            pen = c[3]
            for k in stride(from: 0, to: m.count, by: 6) {
                let t = (m[k] - t0) / (1 - t0); var head = c; t0 = m[k]
                if t < 1 {
                    let p = mix(c[0], c[1], t), q = mix(c[1], c[2], t), r = mix(c[2], c[3], t), x = mix(p, q, t), y = mix(q, r, t), z = mix(x, y, t)
                    head = [c[0], p, x, z]; c = [z, y, r, c[3]]
                }
                a.append(head.dropFirst().flatMap { [$0.x, $0.y] }); b.append(Array(m[(k + 1)..<(k + 6)]))
            }
        }
        // An end that stops on another stroke is pulled back by its cap.
        func tuck(_ p: CGPoint, toward next: CGPoint, by k: Double) -> CGPoint { mix(p, next, min(0.45, k * cap / max(hypot(next.x - p.x, next.y - p.y), 1e-6))) }
        if let held {
            let n = b.count - 1
            if held[0] > 0 { let q = tuck(tail(b[0]), toward: CGPoint(x: b[1][0], y: b[1][1]), by: held[0]); b[0] = [q.x, q.y, b[0][2]] }
            if held[1] > 0 {
                let knee = b[n].count == 5, q = tuck(tail(b[n]), toward: knee ? CGPoint(x: b[n][0], y: b[n][1]) : tail(b[n - 1]), by: held[1])
                b[n] = knee ? [b[n][0], b[n][1], b[n][2], q.x, q.y] : [q.x, q.y, b[n][2]]
            }
        }
        return (a, b)
    }

    /// Vertices with design radii to path segments. `keep` emits every corner so two poses share one structure.
    static func segments(_ subs: [OmniIconData.Sub], _ cfg: OmniConfig, keep: Bool = false, turn: Double = 0, cell: CGSize = CGSize(width: 1, height: 1)) -> [Segment] {
        let mono = cfg.mono
        return subs.flatMap { s -> [Segment] in
            let closed = s.z == 1
            if let d = s.dot {
                // A dot is a square whose corners are as round as it is wide. A nib set down at an angle leaves a diamond.
                let q = d[2] * (0.5 + 0.5 * cfg.stroke / baseStroke), c = q * lerp(1, 0.4, mono) * lerp(1, 0.6, cfg.cut)
                let u = q * cos(cfg.serif * .pi / 4), v = q * sin(cfg.serif * .pi / 4)
                func at(_ p: Double, _ w: Double) -> [Double] { [d[0] + p / cell.width, d[1] + w / cell.height, c] }
                return trace([at(v - u, -u - v), at(u + v, v - u), at(u - v, u + v), at(-u - v, u - v)], true, cfg, keep, turn)
            }
            return cfg.serif > 0 && closed && s.q == nil ? sag(line(s), cfg.serif, keep) : line(s)
        }
        func line(_ s: OmniIconData.Sub) -> [Segment] {
            let closed = s.z == 1
            let v = s.v ?? []
            guard v.count > 1 else { return [] }
            guard mono > 0 else { return trace(v, closed, cfg, keep, turn) }
            guard let m = s.m else { return trace(v.map { $0.count == 3 ? [$0[0], $0[1], lerp($0[2], tight($0[2]), mono)] : $0 }, closed, cfg, keep, turn) }
            let (a, b) = masters(v, m, s.t, cap: cfg.cap == .butt ? 0 : cfg.stroke / 2), last = tail(a[a.count - 1]), first = tail(a[0]), closing = closed && hypot(last.x - first.x, last.y - first.y) > 1e-3
            let out = zip(trace(a, closed, cfg, true, turn, closing: closing, wide: true), trace(b, closed, cfg, true, turn, closing: closing, wide: true)).map { p, q -> Segment in
                switch (p, q) {
                case (.move(let p), .move(let q)): .move(mix(p, q, mono))
                case (.line(let p), .line(let q)): .line(mix(p, q, mono))
                case (.curve(let a, let b, let c), .curve(let d, let e, let f)): .curve(mix(a, d, mono), mix(b, e, mono), mix(c, f, mono))
                default: .close
                }
            }
            return keep ? out : tidy(out)
        }
    }

    /// The straight sides of a closed shape give a little, which draws its corners out to points.
    private static func sag(_ path: [Segment], _ serif: Double, _ keep: Bool) -> [Segment] {
        var area = 0.0, pen = CGPoint.zero, start = CGPoint.zero, lo = CGPoint(x: 99, y: 99), hi = CGPoint(x: -99, y: -99)
        func see(_ p: CGPoint) { lo = CGPoint(x: min(lo.x, p.x), y: min(lo.y, p.y)); hi = CGPoint(x: max(hi.x, p.x), y: max(hi.y, p.y)); pen = p }
        for s in path {
            switch s {
            case .move(let p): start = p; see(p)
            case .line(let p), .curve(_, _, let p): area += pen.x * p.y - pen.y * p.x; see(p)
            case .close: break
            }
        }
        area += pen.x * start.y - pen.y * start.x
        let most = min(0.6, 0.035 * abs(area) / max(1e-6, hypot(hi.x - lo.x, hi.y - lo.y))) // thin shapes give less
        var out: [Segment] = []
        func line(_ p: CGPoint) {
            let a = pen, dx = p.x - a.x, dy = p.y - a.y, l = hypot(dx, dy), d = l < 1e-6 ? 0 : (area < 0 ? 1 : -1) * serif * min(most, 0.055 * max(0, l - 1.2)) * (4.0 / 3) / l
            func by(_ t: Double) -> CGPoint { CGPoint(x: a.x + dx * t + dy * d, y: a.y + dy * t - dx * d) }
            out.append(d != 0 || keep ? .curve(by(1.0 / 3), by(2.0 / 3), p) : .line(p)); pen = p
        }
        for s in path {
            switch s {
            case .line(let p): line(p)
            case .close: if hypot(pen.x - start.x, pen.y - start.y) > 1e-3 { line(start) }; out.append(s)
            case .move(let p), .curve(_, _, let p): out.append(s); pen = p
            }
        }
        return out
    }

    // MARK: The serif axis

    // The pen is an ellipse held at an angle. Strokes are drawn in the pen's own space, where it is round, and mapped back.
    static func heavy(_ serif: Double) -> Double { 1 + 0.3 * serif }

    static func nib(_ serif: Double, inverse: Bool = false) -> Matrix {
        let q = (1 - 0.55 * serif) / heavy(serif), k = inverse ? 1 / q : q, angle = -25 * Double.pi / 180, c = cos(angle), s = sin(angle)
        return Matrix(c * c + k * s * s, (1 - k) * c * s, (1 - k) * c * s, s * s + k * c * c, 0, 0)
    }

    /// How far the wedges on both ends of a line have grown while it is being drawn: they need some line to stand on, and its true end.
    static func wedges(_ t0: Double, _ t1: Double) -> (Double, Double) {
        func at(_ v: Double, _ n: Double) -> Double { max(0, min(1, v / n)) }
        return t0 > t1 + 1e-6 ? (at(t1, 0.3), at(1 - t0, 0.3)) : ((1 - at(t0, 0.2)) * at(t1 - t0, 0.3), (1 - at(1 - t1, 0.2)) * at(t1 - t0, 0.3))
    }

    /// Wedges on the free ends of open lines. `shown` fades the first and the last end while a line is being drawn.
    static func serifs(_ path: [Segment], _ subs: [OmniIconData.Sub], width w: Double, serif: Double, shown: (Double, Double) = (1, 1)) -> [Segment] {
        let pen = nib(serif), W = w * heavy(serif)
        var runs: [(points: [CGPoint], closed: Bool)] = [], out: [Segment] = []
        for s in path {
            switch s {
            case .move(let p): runs.append(([p], false))
            case .line(let p): runs[runs.count - 1].points.append(p)
            case .curve(let a, let b, let p): runs[runs.count - 1].points += [a, b, p]
            case .close: runs[runs.count - 1].closed = true
            }
        }
        /// Half the width of the pen, measured along a direction.
        func reach(_ x: Double, _ y: Double) -> Double { hypot(pen.a * x + pen.b * y, pen.c * x + pen.d * y) * W / 2 }
        for (i, run) in runs.enumerated() where !run.closed && i < subs.count && subs[i].v != nil {
            let pts = run.points, z = pts.count - 1
            let seam = hypot(pts[z].x - pts[0].x, pts[z].y - pts[0].y) < 0.1
            for end in 0...1 {
                let k = seam ? 0 : serif * (subs[i].e?[end] ?? 1) * (end == 0 ? shown.0 : shown.1)
                let e = pts[end == 1 ? z : 0], others = end == 1 ? pts.reversed().dropFirst() : pts.dropFirst()
                let from = others.first { hypot($0.x - e.x, $0.y - e.y) > 0.02 } ?? CGPoint(x: e.x - 1, y: e.y)
                let l = hypot(e.x - from.x, e.y - from.y), dx = (e.x - from.x) / l, dy = (e.y - from.y) / l
                let h = reach(-dy, dx) * 0.98, tip = reach(dx, dy) * min(1, k * 12), back = -2.2 * W * k, wide = h + 0.9 * W * k
                func at(_ a: Double, _ b: Double) -> CGPoint { CGPoint(x: e.x + dx * a - dy * b, y: e.y + dy * a + dx * b) }
                out += [.move(at(back, h)), .curve(at(back * 0.35, h), at(tip - 0.2 * W * k, h + (wide - h) * 0.35), at(tip + 0.16 * W * k, wide)), .line(at(tip, 0)),
                        .line(at(tip + 0.16 * W * k, -wide)), .curve(at(tip - 0.2 * W * k, -h - (wide - h) * 0.35), at(back * 0.35, -h), at(back, -h)), .close]
            }
        }
        return out
    }

    /// Where a vertex, knee or curve ends.
    private static func tail(_ p: [Double]) -> CGPoint { p.count == 3 ? CGPoint(x: p[0], y: p[1]) : CGPoint(x: p[p.count - 2], y: p[p.count - 1]) }

    /// Drops lines and corners that have shrunk to a point.
    private static func tidy(_ path: [Segment]) -> [Segment] {
        var pen = CGPoint.zero
        func still(_ p: CGPoint) -> Bool { hypot(p.x - pen.x, p.y - pen.y) < 1e-6 }
        return path.filter { s in
            switch s {
            case .move(let p): pen = p; return true
            case .line(let p): defer { pen = p }; return !still(p)
            case .curve(let a, let b, let p): defer { pen = p }; return !(still(a) && still(b) && still(p))
            case .close: return true
            }
        }
    }

    private static func trace(_ v: [[Double]], _ closed: Bool, _ cfg: OmniConfig, _ keep: Bool, _ turn: Double, closing given: Bool? = nil, wide: Bool = false) -> [Segment] {
        var out: [Segment] = []
        let n = v.count, last = tail(v[n - 1]), first = tail(v[0])
        let closing = given ?? (closed && hypot(last.x - first.x, last.y - first.y) > 1e-3)
        func at(_ i: Int) -> Corner? {
            guard v[i].count == 3 else { return nil }
            let inc = i > 0 ? tail(v[i - 1]) : closing ? last : nil
            let next = i < n - 1 ? (v[i + 1].count == 3 ? tail(v[i + 1]) : nil) : closing ? first : nil
            guard let inc, let next else { return nil }
            return corner(v[i], inc, next, cfg, keep, turn)
        }
        let c0 = at(0)
        var pen = c0?.b ?? first
        // Two corners that use up a whole edge leave a zero-length line between them; skip it.
        func line(_ p: CGPoint) { if keep || hypot(p.x - pen.x, p.y - pen.y) >= 1e-6 { out.append(.line(p)) }; pen = p }
        func round(_ c: Corner) { line(c.a); out.append(.curve(c.c1, c.c2, c.b)); pen = c.b }
        out.append(.move(pen))
        for i in 1..<n {
            let p = v[i], end = tail(p)
            if p.count == 6 {
                if wide { line(pen) }
                out.append(.curve(CGPoint(x: p[0], y: p[1]), CGPoint(x: p[2], y: p[3]), end)); pen = end
                if wide { line(end) }
            } else if p.count == 5 {
                if let c = corner(p, tail(v[i - 1]), end, cfg, true, turn, own: true) { round(c) }
                line(end)
            } else if let c = at(i) { round(c) } else { line(end) }
        }
        if let c0 { round(c0) }
        if closed { out.append(.close) }
        return out
    }

    /// Bows a path. Points move sideways with the square of their distance from the root, so the root holds and the tip whips.
    /// `v` is the amount at 10 units. Straight lines become curves.
    static func bend(_ path: [Segment], _ bends: [(k: OmniIconData.Property, v: Double, at: [Double])]) -> [Segment] {
        if bends.isEmpty { return path }
        var out: [Segment] = [], pen = CGPoint.zero, start = CGPoint.zero
        func shift(_ p: CGPoint, near: CGPoint? = nil) -> CGPoint { // `near` is the end point a handle belongs to; following its tangent keeps joins smooth
            var d = p; let e = near ?? p
            for b in bends {
                let a = b.k == .bx ? e.y - b.at[1] : e.x - b.at[0], h = b.k == .bx ? p.y - e.y : p.x - e.x
                let s = b.v * (a * a + 2 * a * h) / 100
                if b.k == .bx { d.x += s } else { d.y += s }
            }
            return d
        }
        func curve(_ a: CGPoint, _ b: CGPoint, _ p: CGPoint) { out.append(.curve(shift(a, near: pen), shift(b, near: p), shift(p))); pen = p }
        func line(_ p: CGPoint) {
            func at(_ t: Double) -> CGPoint { CGPoint(x: pen.x + (p.x - pen.x) * t, y: pen.y + (p.y - pen.y) * t) }
            curve(at(1.0 / 3), at(2.0 / 3), p)
        }
        for s in path {
            switch s {
            case .move(let p): pen = p; start = p; out.append(.move(shift(p)))
            case .line(let p): line(p)
            case .curve(let a, let b, let p): curve(a, b, p)
            case .close: if hypot(pen.x - start.x, pen.y - start.y) > 1e-3 { line(start) }; out.append(.close)
            }
        }
        return out
    }

    // MARK: Matrices

    static func about(_ m: Matrix, _ x: Double, _ y: Double) -> Matrix {
        Matrix(translationX: -x, y: -y).concatenating(m).concatenating(Matrix(translationX: x, y: y))
    }

    private static func layer(_ k: OmniIconData.Property, _ v: Double, _ at: [Double]?) -> Matrix {
        let o = at ?? [0, 0]
        switch k {
        case .x: return Matrix(translationX: v, y: 0)
        case .y: return Matrix(translationX: 0, y: v)
        case .rot: return about(Matrix(rotationAngle: v * .pi / 180), o[0], o[1])
        case .kx: return about(Matrix(1, 0, tan(v * .pi / 180), 1, 0, 0), o[0], o[1])
        case .ky: return about(Matrix(1, tan(v * .pi / 180), 0, 1, 0, 0), o[0], o[1])
        case .s: return about(Matrix(scaleX: v, y: v), o[0], o[1])
        case .sx: return about(Matrix(scaleX: v, y: 1), o[0], o[1])
        case .sy: return about(Matrix(scaleX: 1, y: v), o[0], o[1])
        default: return .identity
        }
    }

    static func rootTransform(_ cfg: OmniConfig) -> Matrix {
        let fx = cfg.flip == .horizontal || cfg.flip == .both, fy = cfg.flip == .vertical || cfg.flip == .both
        return about(Matrix(scaleX: fx ? -1 : 1, y: fy ? -1 : 1), 12, 12).concatenating(about(Matrix(rotationAngle: cfg.rotate * .pi / 180), 12, 12))
    }

    // MARK: Paint operations

    private struct PartState { var m = Matrix.identity, grow = 1.0, gone = false, o = 1.0, trim = 1.0, trim0 = 0.0, fill: Double?, w = 1.0, path: [Segment] = [] }

    static func resolve(_ icon: OmniIconData, _ pose: Pose, _ cfg: OmniConfig, neutral: Bool = false) -> [PaintOp] {
        let solid = cfg.variant == .solid, duo = cfg.variant == .duotone
        let cell = cell(icon, cfg), root = matrix(cell)
        var states: [PartState] = [], byID: [String: Int] = [:]
        for (i, p) in icon.parts.enumerated() {
            byID[p.id] = i
            var st = PartState(m: root), bends: [(k: OmniIconData.Property, v: Double, at: [Double])] = [], turn = 0.0
            let animatedOpacity = icon.tracks.contains { $0.k == .o && $0.p.contains(p.id) }
            st.o = p.hidden != nil && !(neutral && animatedOpacity) ? 0 : 1
            for (k, t) in icon.tracks.enumerated() where t.p.contains(p.id) && t.k != .d {
                let v = pose.vals[k] ?? (t.k == .o ? st.o : t.k.rest)
                if neutral { if t.k == .fill { st.fill = v }; continue }
                switch t.k {
                case .bx, .by: if v != 0 { bends.append((t.k, v, t.at ?? [0, 0])) }
                case .o: st.o = v
                case .trim: st.trim = v
                case .trim0: st.trim0 = v
                case .fill: st.fill = v
                case .w: st.w = v
                default:
                    st.m = layer(t.k, v, t.at).concatenating(st.m)
                    if t.k == .rot, t.fix != nil { turn += v * .pi / 180 }
                    if t.k == .s { st.grow *= min(1, abs(v)) } // shrinking thins a line, swelling must not fatten it
                    if t.k == .s || t.k == .sx || t.k == .sy, abs(v) < 0.02 { st.gone = true }
                }
            }
            if st.gone { st.o = 0 }
            // Parts are transformed here, not in the renderer, so a squashed shape keeps an even stroke.
            st.path = bend(segments(pose.geo[i], cfg, keep: neutral, turn: turn, cell: cell), bends).map { $0.applying(st.m) }
            states.append(st)
        }
        var ops: [PaintOp] = []
        let pen = nib(cfg.serif, inverse: true)
        for (i, p) in icon.parts.enumerated() {
            let st = states[i], paint: PaintOp.Paint = p.accent != nil ? .accent : .color
            let w = cfg.stroke * (p.thin != nil ? cfg.detail : 1) * st.w * st.grow
            var clip: (path: [Segment], part: String?)?
            let trims = !solid && (cfg.roundness > 1 || cfg.balance != 0 || cfg.serif > 0)
            switch p.clip ?? (trims ? p.inside.map { .part($0) } : nil) {
            case .rect(let r): 
                let box: [Segment] = [.move(CGPoint(x: r[0], y: r[1])), .line(CGPoint(x: r[0] + r[2], y: r[1])), .line(CGPoint(x: r[0] + r[2], y: r[1] + r[3])), .line(CGPoint(x: r[0], y: r[1] + r[3])), .close]
                clip = (box.map { $0.applying(root) }, nil)
            case .part(let id): if let j = byID[id], j < states.count { clip = (states[j].path, id) }
            case nil: break
            }
            let base = PaintOp(part: p.id, path: st.path, clip: clip, paint: paint, alpha: st.o)
            func stroke(width: Double? = nil, erase: Bool = false) {
                var op = base; op.mode = .stroke; op.width = width ?? w; op.erase = erase
                // trim0 ahead of trim is a gap that travels along the line: both ends of it are drawn.
                op.t0 = st.trim0; op.t1 = st.trim
                if op.t0 > op.t1 + 1e-6 { if op.t1 < 0.002 { op.t1 = 1 } else if op.t0 > 0.998 { op.t0 = 0 } }
                if abs(op.t1 - op.t0) < 0.002 { op.alpha = 0 }
                guard cfg.serif > 0 else { ops.append(op); return }
                if width != nil { op.width += w * 0.3 * cfg.serif; ops.append(op); return }
                op.nib = true; op.width = w * heavy(cfg.serif); op.path = op.path.map { $0.applying(pen) }
                ops.append(op)
                guard pose.geo[i].contains(where: { $0.v != nil && $0.z != 1 }) else { return }
                var ends = base; ends.erase = erase; ends.ends = true; ends.alpha = op.alpha
                ends.path = serifs(st.path, pose.geo[i], width: w, serif: cfg.serif, shown: wedges(op.t0, op.t1))
                ops.append(ends)
            }
            func fill(alpha: Double? = nil, paint: PaintOp.Paint? = nil, erase: Bool = false, tracked: Bool = false) {
                var op = base; op.alpha = alpha ?? st.o; op.paint = paint ?? base.paint; op.erase = erase; op.tracked = tracked
                ops.append(op)
            }
            let closed = p.role != .line && p.role != .detail
            if p.halo != nil {
                // A closed shape simply covers what is behind it. Only the solid variant, where both are one color, needs a gap.
                if closed { fill(erase: true) }
                if !closed || solid { stroke(width: (p.role == .body || !closed ? w : 0) + cfg.gap * 2 * st.grow, erase: true) }
            }
            switch p.role {
            case .body:
                // In a state set, `fill` decides what is filled; in a gesture it only adds to the variant.
                let own = st.fill != nil && (icon.states != nil || !solid)
                let a = max(solid && !own ? 1 : 0, duo ? cfg.fillOpacity : 0, st.fill ?? 0)
                if a > 0 || own {
                    let strong = a > cfg.fillOpacity || !duo
                    fill(alpha: neutral && own ? 1 : st.o * a, paint: strong ? paint : p.accent != nil && cfg.accent != nil ? .accent : .fill, tracked: own)
                }
                stroke()
            case .line: stroke()
            case .detail: stroke(erase: solid)
            case .dot, .fill: fill()
            case .pip, .glyph: fill(erase: solid)
            case .tint: if duo { fill(alpha: st.o * cfg.fillOpacity, paint: .fill) }
            }
        }
        return ops
    }
}
