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

    static func gesture(_ icon: OmniIconData, at ms: Double, intensity: Double = 1) -> Pose {
        var pose = rest(icon)
        guard icon.states == nil, ms > 0, ms < icon.dur else { return pose }
        pose.vals = icon.tracks.map { t in
            t.t.map { keys in amplify(t, value(keys.map { ($0.ms, $0.value, $0.ease) }, at: ms), intensity) }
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
                    return amplify(t, value(keys.map { ($0.ms, $0.value, $0.ease) }, at: ms), intensity) + ((from.vals[i] ?? t.k.rest) - t.k.rest) * max(0, 1 - ms / 140)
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
            return out
        }
    }

    // MARK: Corners

    private struct Corner { let a, c1, c2, b: CGPoint }

    private static func corner(_ p: [Double], _ prev: CGPoint, _ next: CGPoint, _ cfg: OmniConfig, _ keep: Bool, _ turn: Double) -> Corner? {
        let o = CGPoint(x: p[0], y: p[1])
        let flat = keep ? Corner(a: o, c1: o, c2: o, b: o) : nil
        var ax = prev.x - p[0], ay = prev.y - p[1], bx = next.x - p[0], by = next.y - p[1]
        let d1 = hypot(ax, ay), d2 = hypot(bx, by)
        if d1 < 1e-6 || d2 < 1e-6 { return flat }
        ax /= d1; ay /= d1; bx /= d2; by /= d2
        let theta = acos(max(-1, min(1, ax * bx + ay * by)))
        if theta < 0.02 || theta > .pi - 0.02 { return flat }
        var r = p[2] * cfg.roundness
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
        let tangent = tan(theta / 2), lim = min(d1, d2) * (0.27 + 0.23 * open)
        let t = min(r / tangent, lim), rr = t * tangent
        let h0 = 4.0 / 3 * tan((.pi - theta) / 4) * rr
        let d = min(t * (1 + 0.6 * cfg.smoothing), lim)
        let q = d - min((d - t + 0.75 * h0) / 0.75, d)
        return Corner(a: CGPoint(x: p[0] + ax * d, y: p[1] + ay * d), c1: CGPoint(x: p[0] + ax * q, y: p[1] + ay * q),
                      c2: CGPoint(x: p[0] + bx * q, y: p[1] + by * q), b: CGPoint(x: p[0] + bx * d, y: p[1] + by * d))
    }

    /// Vertices with design radii to path segments. `keep` emits every corner so two poses share one structure.
    static func segments(_ subs: [OmniIconData.Sub], _ cfg: OmniConfig, keep: Bool = false, turn: Double = 0) -> [Segment] {
        var out: [Segment] = []
        for s in subs {
            var v = s.v ?? [], closed = s.z == 1
            if let d = s.dot {
                let (x, y) = (d[0], d[1]), q = d[2] * (0.5 + 0.5 * cfg.stroke / baseStroke)
                v = [[x - q, y - q, q], [x + q, y - q, q], [x + q, y + q, q], [x - q, y + q, q]]; closed = true
            }
            guard v.count > 1 else { continue }
            let n = v.count
            func end(_ i: Int) -> CGPoint { v[i].count == 3 ? CGPoint(x: v[i][0], y: v[i][1]) : CGPoint(x: v[i][4], y: v[i][5]) }
            let last = end(n - 1), first = end(0)
            let closing = closed && hypot(last.x - first.x, last.y - first.y) > 1e-3
            func at(_ i: Int) -> Corner? {
                guard v[i].count == 3 else { return nil }
                let inc = i > 0 ? end(i - 1) : closing ? last : nil
                let next = i < n - 1 ? (v[i + 1].count == 3 ? end(i + 1) : nil) : closing ? first : nil
                guard let inc, let next else { return nil }
                return corner(v[i], inc, next, cfg, keep, turn)
            }
            let c0 = at(0)
            var pen = c0?.b ?? first
            // Two corners that use up a whole edge leave a zero-length line between them; skip it.
            func line(_ p: CGPoint) { if keep || hypot(p.x - pen.x, p.y - pen.y) >= 1e-6 { out.append(.line(p)) }; pen = p }
            out.append(.move(pen))
            for i in 1..<n {
                let p = v[i]
                if p.count == 6 { out.append(.curve(CGPoint(x: p[0], y: p[1]), CGPoint(x: p[2], y: p[3]), CGPoint(x: p[4], y: p[5]))); pen = end(i); continue }
                if let c = at(i) { line(c.a); out.append(.curve(c.c1, c.c2, c.b)); pen = c.b } else { line(end(i)) }
            }
            if let c0 { line(c0.a); out.append(.curve(c0.c1, c0.c2, c0.b)) }
            if closed { out.append(.close) }
        }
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
        var states: [PartState] = [], byID: [String: Int] = [:]
        for (i, p) in icon.parts.enumerated() {
            byID[p.id] = i
            var st = PartState(), bends: [(k: OmniIconData.Property, v: Double, at: [Double])] = [], turn = 0.0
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
            st.path = bend(segments(pose.geo[i], cfg, keep: neutral, turn: turn), bends).map { $0.applying(st.m) }
            states.append(st)
        }
        var ops: [PaintOp] = []
        for (i, p) in icon.parts.enumerated() {
            let st = states[i], paint: PaintOp.Paint = p.accent != nil ? .accent : .color
            let w = cfg.stroke * (p.thin != nil ? cfg.detail : 1) * st.w * st.grow
            var clip: (path: [Segment], part: String?)?
            let trims = !solid && (cfg.roundness > 1 || cfg.balance != 0)
            switch p.clip ?? (trims ? p.inside.map { .part($0) } : nil) {
            case .rect(let r): clip = ([.move(CGPoint(x: r[0], y: r[1])), .line(CGPoint(x: r[0] + r[2], y: r[1])), .line(CGPoint(x: r[0] + r[2], y: r[1] + r[3])), .line(CGPoint(x: r[0], y: r[1] + r[3])), .close], nil)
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
                ops.append(op)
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
