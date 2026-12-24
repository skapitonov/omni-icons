import CoreGraphics
import Foundation

/// SVG output, matching web/engine.js.
public enum OmniSVG {
    public enum Trigger: String, Sendable { case loop, hover }

    /// A static SVG of one icon or state. Colors left nil become `currentColor`.
    public static func string(_ name: OmniIconName, config: OmniConfig = .init(), size: Double = 24, label: String? = nil) -> String? {
        guard let (icon, state) = OmniLibrary.shared.find(name) else { return nil }
        let ops = Engine.resolve(icon, Engine.rest(icon, state: state), config).filter { $0.alpha > 0 }
        return open(config, size, label) + tree(ops, config, uid(icon, config, "\(state)")).map(\.text).joined() + "</svg>"
    }

    /// One path, no strokes or masks: for VectorDrawable, icon fonts and design tools. Colors and duotone tints are lost.
    public static func flattened(_ name: OmniIconName, config: OmniConfig = .init(), size: Double = 24, label: String? = nil) -> String? {
        guard let path = flattenedPath(name, config: config) else { return nil }
        var c = config; c.rotate = 0; c.flip = .none
        return "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(n(size))\" height=\"\(n(size))\" viewBox=\"0 0 24 24\" fill=\"\(color(.color, c))\"\(aria(label))><path d=\"\(data(path))\"/></svg>"
    }

    /// The icon's silhouette as a single filled path on the 24 grid.
    public static func flattenedPath(_ name: OmniIconName, config: OmniConfig = .init()) -> CGPath? {
        guard let (icon, state) = OmniLibrary.shared.find(name) else { return nil }
        var result: CGPath = CGMutablePath()
        for op in Engine.resolve(icon, Engine.rest(icon, state: state), config) where op.alpha > 0 && !(op.mode == .fill && op.alpha <= config.fillOpacity) {
            var shape = op.outline(config)
            if let c = op.clip { shape = shape.intersection(CGPath.make(c.path)) }
            result = op.erase ? result.subtracting(shape) : result.union(shape)
        }
        var root = Engine.rootTransform(config)
        return result.copy(using: &root)
    }

    static func color(_ p: PaintOp.Paint, _ c: OmniConfig) -> String {
        let base = c.color?.hex ?? "currentColor"
        return switch p { case .color: base; case .accent: c.accent?.hex ?? base; case .fill: c.fill?.hex ?? base }
    }

    // MARK: Text

    static func n(_ v: Double) -> String {
        let r = (v * 1000).rounded() / 1000
        if r == r.rounded() { return String(Int(r)) }
        var s = String(format: "%.3f", r)
        while s.hasSuffix("0") { s.removeLast() }
        return s
    }

    private static func pt(_ p: CGPoint) -> String { "\(n(p.x)) \(n(p.y))" }

    static func data(_ path: [Segment]) -> String {
        path.map { s in
            switch s {
            case .move(let p): "M\(pt(p))"
            case .line(let p): "L\(pt(p))"
            case .curve(let a, let b, let p): "C\(pt(a)) \(pt(b)) \(pt(p))"
            case .close: "Z"
            }
        }.joined()
    }

    static func data(_ path: CGPath) -> String {
        var out = ""
        path.applyWithBlock { e in
            let p = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: out += "M\(pt(p[0]))"
            case .addLineToPoint: out += "L\(pt(p[0]))"
            case .addQuadCurveToPoint: out += "Q\(pt(p[0])) \(pt(p[1]))"
            case .addCurveToPoint: out += "C\(pt(p[0])) \(pt(p[1])) \(pt(p[2]))"
            case .closeSubpath: out += "Z"
            @unknown default: break
            }
        }
        return out
    }

    static func matrix(_ m: Matrix) -> String? {
        let v = [m.a, m.b, m.c, m.d, m.tx, m.ty], id = [1.0, 0, 0, 1, 0, 0]
        if zip(v, id).allSatisfy({ abs($0 - $1) < 1e-7 }) { return nil }
        return "matrix(" + v.map { x in
            let r = (x * 1e5).rounded() / 1e5
            if r == r.rounded() { return String(Int(r)) }
            var s = String(format: "%.5f", r); while s.hasSuffix("0") { s.removeLast() }
            return s
        }.joined(separator: " ") + ")"
    }

    private static func aria(_ label: String?) -> String {
        guard let label else { return " aria-hidden=\"true\"" }
        return " role=\"img\" aria-label=\"\(escape(label))\""
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func open(_ c: OmniConfig, _ size: Double, _ label: String?) -> String {
        let cap = switch c.lineCap { case .square: "square"; case .butt: "butt"; default: "round" }
        return "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(n(size))\" height=\"\(n(size))\" viewBox=\"0 0 24 24\" fill=\"none\" stroke-linecap=\"\(cap)\" stroke-linejoin=\"\(c.lineJoin == .miter ? "miter" : "round")\"\(aria(label))>"
    }

    private static func uid(_ icon: OmniIconData, _ c: OmniConfig, _ extra: String) -> String {
        var h: UInt32 = 5381
        let key = [icon.id, extra, c.variant.rawValue, n(c.stroke), n(c.roundness), n(c.balance), n(c.gap)] + (c.mono != 0 || c.cut != 0 ? [n(c.mono), n(c.cut)] : []) + (c.serif != 0 ? ["s\(n(c.serif))"] : [])
        for u in key.joined(separator: "|").utf16 { h = (h &* 33) ^ UInt32(u) }
        return "o" + String(h, radix: 36)
    }

    // MARK: Tree

    struct Node {
        var tag: String
        var attrs: [(String, String?)] = []
        var children: [Node]?

        var text: String {
            let a = attrs.compactMap { k, v in v.map { " \(k)=\"\($0)\"" } }.joined()
            guard let children else { return "<\(tag)\(a)/>" }
            return "<\(tag)\(a)>" + children.map(\.text).joined() + "</\(tag)>"
        }
    }

    private static func leaf(_ op: PaintOp, _ c: OmniConfig) -> Node {
        let paint = op.erase ? "#000" : color(op.paint, c)
        var a: [(String, String?)] = [("d", data(op.path)), ("transform", op.nib ? matrix(Engine.nib(c.serif)) : nil)]
        if op.mode == .fill { a += [("fill", paint), ("fill-rule", "evenodd")] } else {
            a += [("stroke", paint), ("stroke-width", n(op.width)), ("pathLength", op.isDashed ? "1" : nil),
                  ("stroke-dasharray", !op.isDashed ? nil : op.t1 < op.t0 ? "\(n(op.t1)) \(n(op.t0 - op.t1)) \(n(1 - op.t0)) 2" : "\(n(op.t1 - op.t0)) 2"),
                  ("stroke-dashoffset", op.isDashed && op.t0 != 0 && op.t1 > op.t0 ? n(-op.t0) : nil)]
        }
        a.append(("opacity", op.alpha < 0.999 ? n(op.alpha) : nil))
        return Node(tag: "path", attrs: a)
    }

    private static func tree(_ ops: [PaintOp], _ c: OmniConfig, _ uid: String,
                             wrap: (PaintOp?, String, Node) -> Node = { _, _, n in n }) -> [Node] {
        var nodes: [Node] = [], defs: [Node] = [], ids = 0
        func painted(_ op: PaintOp) -> Node {
            var node = wrap(op, op.part, leaf(op, c))
            if let clip = op.clip {
                let id = "\(uid)c\(ids)"; ids += 1
                var shape = Node(tag: "path", attrs: [("d", data(clip.path))])
                if let part = clip.part { shape = wrap(nil, part, shape) }
                defs.append(Node(tag: "clipPath", attrs: [("id", id)], children: [shape]))
                node = Node(tag: "g", attrs: [("clip-path", "url(#\(id))")], children: [node])
            }
            return node
        }
        var i = 0
        while i < ops.count {
            guard ops[i].erase else { nodes.append(painted(ops[i])); i += 1; continue }
            var cuts: [Node] = []
            while i < ops.count, ops[i].erase { cuts.append(painted(ops[i])); i += 1 }
            if nodes.isEmpty { continue }
            let id = "\(uid)m\(ids)"; ids += 1
            defs.append(Node(tag: "mask", attrs: [("id", id), ("maskUnits", "userSpaceOnUse"), ("x", "-12"), ("y", "-12"), ("width", "48"), ("height", "48")],
                             children: [Node(tag: "path", attrs: [("d", "M-12-12H36V36H-12Z"), ("fill", "#fff")])] + cuts))
            nodes = [Node(tag: "g", attrs: [("mask", "url(#\(id))")], children: nodes)]
        }
        if c.flip != .none || c.rotate.truncatingRemainder(dividingBy: 360) != 0 {
            nodes = [Node(tag: "g", attrs: [("transform", matrix(Engine.rootTransform(c)))], children: nodes)]
        }
        return defs.isEmpty ? nodes : [Node(tag: "defs", children: defs)] + nodes
    }

    // MARK: Animated

    private typealias Key = (ms: Double, value: Double, ease: String)

    /// A self-contained SVG that performs its motion with CSS (and SMIL for morphs). No script.
    public static func animated(_ name: OmniIconName, config c: OmniConfig = .init(), size: Double = 24, trigger: Trigger = .loop, rest: Double = 1100, label: String? = nil) -> String? {
        guard let (found, state) = OmniLibrary.shared.find(name) else { return nil }
        let icon = found.solo == nil ? found : found.turned(state)
        let id = uid(icon, c, "a" + trigger.rawValue), span = icon.dur / c.speed, count = icon.states?.count ?? 0
        let total = count > 0 ? Double(count) * (rest + span) : span + (trigger == .loop ? rest : 0)

        let change = Engine.morphSpan(icon), cell = Engine.cell(icon, c), root = Engine.matrix(cell), cx = cell.width, cy = cell.height
        func timeline(_ t: OmniIconData.Track) -> [Key] {
            if let keys = t.t?.map({ ($0.ms / c.speed, Engine.amplify(t, $0.value, c.intensity), $0.ease) as Key }) {
                if count == 0 { return keys }
                // A flourish performs once per change.
                return [(0, t.k.rest, "l")] + (0..<count).flatMap { i in keys.enumerated().map { q, k in (rest + Double(i) * (rest + span) + k.ms, k.value, q > 0 ? k.ease : "l") } }
            }
            func val(_ i: Int) -> Double { t.v?[i] ?? Double(i) }
            let w = t.w!
            var out: [Key] = [(0, t.v?[0] ?? 0, "l")], clock = 0.0
            for i in 0..<count {
                let j = (i + 1) % count, (a, b) = j < i ? (change - w.end, change - w.start) : (w.start, w.end)
                clock += rest
                out += [(clock + a / c.speed, val(i), "l"), (clock + b / c.speed, val(j), w.ease)]
                clock += span
            }
            return out
        }

        var css: [String] = []
        func frames<V>(_ name: String, _ keys: [(ms: Double, value: V, ease: String)], _ body: @escaping (V) -> String) {
            var s = "@keyframes \(name){"
            for (i, k) in keys.enumerated() {
                let curve = i + 1 < keys.count ? Engine.ease(keys[i + 1].ease) : nil
                let e = curve.map { ";animation-timing-function:" + ($0.isEmpty ? "step-end" : "cubic-bezier(\($0.map(plain).joined(separator: ",")))") } ?? ""
                s += "\(n(k.ms / total * 100))%{\(body(k.value))\(e)}"
            }
            if let last = keys.last, last.ms < total - 0.5 { s += "100%{\(body(last.value))}" }
            css.append(s + "}")
        }
        func rule(_ cls: String, _ base: String = "") {
            if !base.isEmpty { css.append(".\(cls){\(base)}") }
            let sel = trigger == .hover && count == 0 ? "svg:hover .\(cls),:is(button,a):hover .\(cls)" : ".\(cls)"
            css.append("\(sel){animation:\(cls) \(n(total / 1000))s \(trigger == .loop || count > 0 ? "infinite" : "1") both}")
        }
        func declaration(_ k: OmniIconData.Property) -> ((Double) -> String)? {
            switch k {
            case .x: { "transform:translateX(\(n($0 * cx))px)" }
            case .y: { "transform:translateY(\(n($0 * cy))px)" }
            // In a fitted cell a turn happens in the space of the drawing, so a shape that spins onto itself still does.
            case .rot: { cx == 1 && cy == 1 ? "transform:rotate(\(n($0))deg)" : "transform:scale(\(n(cx)),\(n(cy))) rotate(\(n($0))deg) scale(\(n(1 / cx)),\(n(1 / cy)))" }
            case .kx: { "transform:skewX(\(n(lean($0, cx / cy)))deg)" }
            case .ky: { "transform:skewY(\(n(lean($0, cy / cx)))deg)" }
            case .s: { "transform:scale(\(n($0)))" }
            case .sx: { "transform:scaleX(\(n($0)))" }
            case .sy: { "transform:scaleY(\(n($0)))" }
            case .o: { "opacity:\(n($0))" }
            default: nil
            }
        }
        // Several tracks on one attribute: a key wherever any of them has one, and every 20 ms while something moves.
        func sampled(_ lines: [[Key]]) -> [(ms: Double, value: [Double], ease: String)] {
            let marks = Set(lines.flatMap { $0.map { ($0.ms * 1000 + 0.5).rounded(.down) / 1000 } }).sorted()
            func at(_ ms: Double) -> [Double] { lines.map { Engine.value($0, at: ms) } }
            func still(_ x: [Double], _ y: [Double]) -> Bool { zip(x, y).allSatisfy { abs($0 - $1) < 1e-9 } }
            var out: [(ms: Double, value: [Double], ease: String)] = []
            for (i, ms) in marks.enumerated() {
                if i > 0 {
                    let a = marks[i - 1], steps = max(1, Int(((ms - a) / 20).rounded(.up))), from = at(a)
                    if still(from, at((a + ms) / 2)) { if ms - a > 0.01, !still(from, at(ms)) { out.append((ms - 0.01, from, "l")) } }
                    else { for q in 1..<max(steps, 1) { let x = a + (ms - a) * Double(q) / Double(steps); out.append((x, at(x), "l")) } }
                }
                out.append((ms, at(ms), "l"))
            }
            return out
        }
        for (k, t) in icon.tracks.enumerated() {
            guard let body = declaration(t.k) else { continue }
            let cls = "\(id)t\(k)"
            frames(cls, timeline(t), body)
            let origin = t.at.map { "transform-box:view-box;transform-origin:\(n($0[0] * cx + root.tx))px \(n($0[1] * cy + root.ty))px;" } ?? ""
            rule(cls, origin + (t.k == .o && icon.parts.contains { t.p.contains($0.id) && $0.hidden != nil } ? "opacity:0;" : ""))
        }
        for (i, p) in icon.parts.enumerated() {
            func mine(_ k: OmniIconData.Property) -> [Key]? { icon.tracks.first { $0.k == k && $0.p.contains(p.id) }.map(timeline) }
            let a = mine(.trim), b = mine(.trim0)
            if a != nil || b != nil {
                func dash(_ v: [Double]) -> String {
                    let len = v[1] - v[0], gap = len < -1e-6 // four values throughout, so the browser can interpolate them
                    let dash = gap ? "\(n(v[1])) \(n(-len)) \(n(1 - v[0])) 2" : a != nil && b != nil ? "\(n(len)) 2 0 2" : "\(n(len)) 2"
                    return "stroke-dasharray:\(dash);stroke-dashoffset:\(gap ? "0" : n(-v[0]));stroke-opacity:\(abs(len) < 0.002 ? 0 : 1)"
                }
                let keys: [(ms: Double, value: [Double], ease: String)]
                if let a, let b {
                    keys = sampled([b, a])
                } else if let a { keys = a.map { ($0.ms, [0, $0.value], $0.ease) } } else { keys = b!.map { ($0.ms, [$0.value, 1], $0.ease) } }
                frames("\(id)d\(i)", keys, dash); rule("\(id)d\(i)")
                if c.serif > 0 { // the wedges stay away until the line has reached them
                    frames("\(id)e\(i)", sampled([b ?? [(0, 0, "l")], a ?? [(0, 1, "l")]])) { v in let s = Engine.wedges(v[0], v[1]); return "opacity:\(n(min(s.0, s.1)))" }
                    rule("\(id)e\(i)")
                }
            }
            if let f = mine(.fill) { frames("\(id)f\(i)", f) { "fill-opacity:\(n(max($0, c.variant == .duotone ? c.fillOpacity : 0)))" }; rule("\(id)f\(i)") }
            if let w = mine(.w) { frames("\(id)w\(i)", w) { "stroke-width:\(n($0 * c.stroke * (p.thin != nil ? c.detail : 1)))" }; rule("\(id)w\(i)") }
        }
        func bends(_ p: OmniIconData.Part) -> [OmniIconData.Track] { icon.tracks.filter { $0.k.isBend && $0.p.contains(p.id) } }
        func smil(_ p: OmniIconData.Part, _ op: PaintOp) -> Node? {
            let bent = bends(p), pen = Engine.nib(c.serif, inverse: true), w = c.stroke * (p.thin != nil ? c.detail : 1)
            func draw(_ subs: [OmniIconData.Sub], _ bends: [(k: OmniIconData.Property, v: Double, at: [Double])]) -> String {
                let path = Engine.bend(Engine.segments(subs, c, keep: true, cell: cell), bends).map { $0.applying(root) }
                return data(op.ends ? Engine.serifs(path, subs, width: w, serif: c.serif) : op.nib ? path.map { $0.applying(pen) } : path)
            }
            if !bent.isEmpty {
                var keys = sampled(bent.map(timeline))
                if let last = keys.last, last.ms < total - 0.5 { keys.append((total, bent.map { _ in 0 }, "l")) }
                var attrs: [(String, String?)] = [
                    ("attributeName", "d"), ("dur", "\(n(total / 1000))s"), ("repeatCount", trigger == .loop || count > 0 ? "indefinite" : "1"),
                    ("keyTimes", keys.map { n(min(1, $0.ms / total)) }.joined(separator: ";")),
                    ("values", keys.map { k in draw(p.g ?? p.gs?[0] ?? [], bent.enumerated().map { ($1.k, k.value[$0], $1.at ?? [0, 0]) }) }.joined(separator: ";")),
                ]
                if trigger == .hover, count == 0 { attrs.append(("begin", "\(id).mouseenter")) }
                return Node(tag: "animate", attrs: attrs)
            }
            guard let gs = p.gs else { return nil }
            var keys: [Key]
            if let t = icon.tracks.first(where: { $0.k == .d && $0.p.contains(p.id) }) { keys = timeline(t) } else {
                keys = [(0, 0, "l")]; var clock = 0.0
                for i in 0..<count { clock += rest; keys += [(clock, Double(i), "l"), (clock + change / c.speed, Double((i + 1) % count), "io")]; clock += span }
            }
            keys.append((total, 0, "l"))
            return Node(tag: "animate", attrs: [
                ("attributeName", "d"), ("dur", "\(n(total / 1000))s"), ("repeatCount", "indefinite"), ("calcMode", "spline"),
                ("keyTimes", keys.map { n(min(1, $0.ms / total)) }.joined(separator: ";")),
                ("keySplines", keys.dropFirst().map { Engine.ease($0.ease).map { plain(max(0, min(1, $0))) }.joined(separator: " ") }.joined(separator: ";")),
                ("values", keys.map { draw(gs[Int($0.value)], []) }.joined(separator: ";")),
            ])
        }
        func has(_ k: OmniIconData.Property, _ part: String) -> Bool { icon.tracks.contains { $0.k == k && $0.p.contains(part) } }
        let ops = Engine.resolve(icon, Engine.rest(icon), c, neutral: true)
        let nodes = tree(ops, c, id) { op, part, node in
            guard let i = icon.parts.firstIndex(where: { $0.id == part }) else { return node }
            var node = node
            guard let op else { // clipPath may not contain <g>, so a moving clip source carries its one track itself
                if let k = icon.tracks.firstIndex(where: { $0.k.isTransform && $0.p.contains(part) }) { node.attrs.append(("class", "\(id)t\(k)")) }
                return node
            }
            var classes: [String] = []
            if op.mode == .stroke, has(.trim, part) || has(.trim0, part) { classes.append("\(id)d\(i)"); node.attrs.append(("pathLength", "1")) }
            if op.tracked { classes.append("\(id)f\(i)") }
            if op.mode == .stroke, !op.erase, has(.w, part) { classes.append("\(id)w\(i)") }
            if op.ends, has(.trim, part) || has(.trim0, part) { classes.append("\(id)e\(i)") }
            if let first = classes.first { node.attrs.append(("class", first)) }
            if let a = smil(icon.parts[i], op) { node.children = [a] }
            for c in classes.dropFirst() { node = Node(tag: "g", attrs: [("class", c)], children: [node]) }
            for (k, t) in icon.tracks.enumerated().reversed() where (t.k.isTransform || t.k == .o) && t.p.contains(part) {
                node = Node(tag: "g", attrs: [("class", "\(id)t\(k)")], children: [node])
            }
            return node
        }
        var head = open(c, size, label)
        if trigger == .hover, icon.parts.contains(where: { !bends($0).isEmpty }) { head = head.replacingOccurrences(of: "<svg ", with: "<svg id=\"\(id)\" ") }
        return head + "<style>" + css.joined() + "@media(prefers-reduced-motion:reduce){[class^=\"\(id)\"]{animation:none!important}}</style>" + nodes.map(\.text).joined() + "</svg>"
    }

    /// A lean of `deg` seen in a cell `k` times as wide as it is tall.
    private static func lean(_ deg: Double, _ k: Double) -> Double { k == 1 ? deg : atan(tan(deg * .pi / 180) * k) * 180 / .pi }

    private static func plain(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(v) }
}

// MARK: - Core Graphics

extension CGPath {
    static func make(_ path: [Segment]) -> CGPath {
        let out = CGMutablePath()
        for s in path {
            switch s {
            case .move(let p): out.move(to: p)
            case .line(let p): out.addLine(to: p)
            case .curve(let a, let b, let p): out.addCurve(to: p, control1: a, control2: b)
            case .close: out.closeSubpath()
            }
        }
        return out
    }
}

extension PaintOp {
    /// The painted region, stroke expanded, on the 24 grid.
    func outline(_ c: OmniConfig) -> CGPath {
        let raw = CGPath.make(path)
        if nib {
            var pen = Engine.nib(c.serif)
            let wide = raw.copy(strokingWithWidth: width, lineCap: c.lineCap, lineJoin: c.lineJoin, miterLimit: 4)
            return (wide.copy(using: &pen) ?? wide).normalized(using: .winding)
        }
        return mode == .fill ? raw.normalized(using: .evenOdd)
            : raw.copy(strokingWithWidth: width, lineCap: c.lineCap, lineJoin: c.lineJoin, miterLimit: 4).normalized(using: .winding)
    }
}

public extension OmniIconData {
    /// Draws the icon at rest, or `ms` into its motion, filling `rect`.
    /// An icon with states moves on to the next one, unless it has a gesture of its own; `changing` asks for the change even then.
    func draw(in ctx: CGContext, rect: CGRect, state: Int = 0, at ms: Double? = nil, changing: Bool = false, config: OmniConfig = .init(), foreground: CGColor) {
        let pose: Pose
        if let ms, let n = states?.count, solo == nil || changing {
            pose = Engine.transition(self, from: Engine.rest(self, state: state), to: (state + 1) % n, at: ms, backward: (state + 1) % n < state, intensity: config.intensity)
        } else { pose = ms.map { Engine.gesture(self, state: state, at: $0, intensity: config.intensity) } ?? Engine.rest(self, state: state) }
        ctx.saveGState(); defer { ctx.restoreGState() }
        ctx.translateBy(x: rect.minX, y: rect.minY); ctx.scaleBy(x: rect.width / Engine.grid, y: rect.height / Engine.grid)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil); defer { ctx.endTransparencyLayer() }
        ctx.concatenate(Engine.rootTransform(config))
        ctx.setLineCap(config.lineCap); ctx.setLineJoin(config.lineJoin); ctx.setMiterLimit(4)
        let base = config.color?.cgColor ?? foreground
        for op in Engine.resolve(self, pose, config) where op.alpha > 0 {
            ctx.saveGState(); defer { ctx.restoreGState() }
            if let c = op.clip { ctx.addPath(CGPath.make(c.path)); ctx.clip() }
            let color = switch op.paint { case .color: base; case .accent: config.accent?.cgColor ?? base; case .fill: config.fill?.cgColor ?? base }
            ctx.setBlendMode(op.erase ? .destinationOut : .normal)
            ctx.setAlpha(op.alpha)
            var path = CGPath.make(op.path)
            if op.isDashed { path = path.trimmed(op.t0, op.t1) }
            if op.nib { // the path is in the space of the pen
                ctx.concatenate(Engine.nib(config.serif)); ctx.addPath(path); ctx.setStrokeColor(color); ctx.setLineWidth(op.width); ctx.strokePath(); continue
            }
            ctx.addPath(path)
            if op.mode == .fill { ctx.setFillColor(color); ctx.fillPath(using: .evenOdd) } else { ctx.setStrokeColor(color); ctx.setLineWidth(op.width); ctx.strokePath() }
        }
    }
}
