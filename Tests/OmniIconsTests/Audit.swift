import CoreGraphics
import Foundation
@testable import OmniIcons

/// Measures drawing flaws a small preview hides. Lengths are grid units.
struct Audit {
    struct Finding: Hashable { let glyph, kind, detail: String }

    let icon: OmniIconData, state: Int, config: OmniConfig
    private var name: String { icon.states?[state] ?? icon.id }

    private var clipped: Set<String> = [], covers: Set<String> = [], order: [String: Int] = [:]

    init(icon: OmniIconData, state: Int, config: OmniConfig) { self.icon = icon; self.state = state; self.config = config }

    mutating func run() -> [Finding] { strokes() + (raster()) }

    // MARK: Geometry of the centerlines

    private struct Line { let part: String, points: [CGPoint], closed: Bool, width: Double, role: OmniIconData.Role, box: CGRect
        /// Direction at the middle.
        var heading: CGVector { let m = points.count / 2, a = points[max(0, m - 1)], b = points[min(points.count - 1, m + 1)], l = max(hypot(b.x - a.x, b.y - a.y), 1e-9); return CGVector(dx: (b.x - a.x) / l, dy: (b.y - a.y) / l) }
        func heading(near p: CGPoint) -> CGVector { let i = points.indices.min { hypot(points[$0].x - p.x, points[$0].y - p.y) < hypot(points[$1].x - p.x, points[$1].y - p.y) }!, a = points[max(0, i - 1)], b = points[min(points.count - 1, i + 1)], l = max(hypot(b.x - a.x, b.y - a.y), 1e-9); return CGVector(dx: (b.x - a.x) / l, dy: (b.y - a.y) / l) }
    }

    private mutating func lines() -> [Line] {
        let roles = Dictionary(uniqueKeysWithValues: icon.parts.map { ($0.id, $0.role) })
        clipped = Set(icon.parts.filter { $0.clip != nil || $0.inside != nil }.map(\.id)); order = Dictionary(uniqueKeysWithValues: icon.parts.enumerated().map { ($1.id, $0) })
        covers = Set(icon.parts.filter { $0.halo != nil && $0.role != .line && $0.role != .detail }.map(\.id))
        return Engine.resolve(icon, Engine.rest(icon, state: state), config)
            .filter { $0.mode == .stroke && $0.alpha > 0.05 && !($0.erase && $0.width > config.stroke * 1.2) } // halos are clearance, not ink
            .flatMap { op in Self.flatten(CGPath.make((op.nib ? op.path.map { $0.applying(Engine.nib(config.serif)) } : op.path)).trimmed(min(op.t0, op.t1), op.t1)).map { Line(part: op.part, points: $0.0, closed: $0.1, width: op.nib ? config.stroke : op.width, role: roles[op.part]!, box: $0.0.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }) } }
    }

    static func flatten(_ path: CGPath) -> [([CGPoint], Bool)] {
        var out: [([CGPoint], Bool)] = [], cur: [CGPoint] = [], start = CGPoint.zero
        func add(_ p: CGPoint) { // resample to about 0.2 units
            guard let l = cur.last else { cur = [p]; return }
            let d = hypot(p.x - l.x, p.y - l.y), n = max(1, Int(d / 0.2))
            for i in 1...n { let t = Double(i) / Double(n); cur.append(CGPoint(x: l.x + (p.x - l.x) * t, y: l.y + (p.y - l.y) * t)) }
        }
        func flush(_ closed: Bool) { if cur.count > 1 { out.append((cur, closed)) }; cur = [] }
        path.applyWithBlock { e in
            let p = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: flush(false); start = p[0]; cur = [p[0]]
            case .addLineToPoint: add(p[0])
            case .addCurveToPoint:
                let a = cur.last ?? p[0]
                for i in 1...12 { let t = Double(i) / 12, u = 1 - t
                    add(CGPoint(x: u*u*u*a.x + 3*u*u*t*p[0].x + 3*u*t*t*p[1].x + t*t*t*p[2].x, y: u*u*u*a.y + 3*u*u*t*p[0].y + 3*u*t*t*p[1].y + t*t*t*p[2].y)) }
            case .addQuadCurveToPoint: add(p[1])
            case .closeSubpath: add(start); flush(true); cur = [start]
            @unknown default: break
            }
        }
        flush(false)
        return out
    }

    private static func nearest(_ p: CGPoint, _ q: [CGPoint]) -> Double { q.reduce(1e9) { min($0, hypot($1.x - p.x, $1.y - p.y)) } }

    private mutating func strokes() -> [Finding] {
        var out: [Finding] = []
        let all = lines()
        for i in all.indices { for j in all.indices where i != j {
            let a = all[i], b = all[j], reach = (a.width + b.width) / 2
            guard a.box.insetBy(dx: -reach - 0.5, dy: -reach - 0.5).intersects(b.box.insetBy(dx: -0.01, dy: -0.01)) else { continue }
            // A part that is clipped, or that a later shape covers, is not visible where these would look.
            let hidden = clipped.contains(a.part) || clipped.contains(b.part) || [a.part, b.part].contains { covers.contains($0) && order[$0]! == max(order[a.part]!, order[b.part]!) }
            let d = a.points.map { Self.nearest($0, b.points) }
            // Doubled: much of one stroke runs inside another without sharing its line.
            let inside = d.filter { $0 < reach * 0.8 }.count, shared = d.filter { $0 < 0.12 }.count
            let h = a.heading, g = b.heading(near: a.points[a.points.count / 2])
            if !hidden, Double(inside) > 0.55 * Double(d.count), Double(shared) < 0.5 * Double(d.count), abs(h.dx * g.dy - h.dy * g.dx) < 0.4 { out.append(.init(glyph: name, kind: "doubled", detail: "\(a.part) on \(b.part)")) }
            // Hairline: strokes that nearly touch.
            if i < j, !hidden, let m = d.min(), m > reach + 0.02, m < reach + 0.4 { out.append(.init(glyph: name, kind: "hairline", detail: "\(a.part)/\(b.part) gap \(String(format: "%.2f", m - reach))")) }
            // Stub: an open end pokes just past the line it meets.
            if !a.closed, !hidden { for end in [d, d.reversed()] {
                guard let hit = end.firstIndex(where: { $0 < 0.1 }), hit > 1 else { continue }
                let over = Double(hit) * 0.2
                if over > 0.25, over < 1.1, end[0] > 0.2, end.dropFirst(hit).contains(where: { $0 > reach }) { out.append(.init(glyph: name, kind: "stub", detail: "\(a.part) \(String(format: "%.1f", over)) past \(b.part)")) }
            } }
        } }
        return out
    }

    // MARK: What is left on the canvas

    private func raster() -> [Finding] {
        let k = 9, s = 26 * k
        let ctx = CGContext(data: nil, width: s, height: s, bitsPerComponent: 8, bytesPerRow: s, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
        ctx.translateBy(x: 0, y: Double(s)); ctx.scaleBy(x: 1, y: -1)
        var c = config; if c.variant == .duotone { c.variant = .outline }
        icon.draw(in: ctx, rect: CGRect(x: k, y: k, width: 24 * k, height: 24 * k), state: state, config: c, foreground: CGColor(gray: 0, alpha: 1))
        let px = Array(UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: s * s)).map { $0 < 128 }
        var seen = [Bool](repeating: false, count: s * s), out: [Finding] = []
        let dots = icon.parts.filter { [.dot, .pip, .fill, .glyph].contains($0.role) }
        let intended: [CGPoint] = dots.flatMap { p in (p.gs?[state] ?? p.g ?? []).map { sub in
            if let d = sub.dot { return CGPoint(x: d[0], y: d[1]) }
            let v = sub.v ?? []; let xs = v.map { $0.count == 3 ? $0[0] : $0[4] }, ys = v.map { $0.count == 3 ? $0[1] : $0[5] }
            return CGPoint(x: (xs.min()! + xs.max()!) / 2, y: (ys.min()! + ys.max()!) / 2)
        } }.map { $0.applying(Engine.matrix(Engine.cell(icon, config))) }
        for start in 0..<(s * s) where !seen[start] {
            var stack = [start], n = 0, sx = 0, sy = 0; let ink = px[start]; seen[start] = true
            while let p = stack.popLast() {
                n += 1; let x = p % s, y = p / s; sx += x; sy += y
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] { let a = x + dx, b = y + dy
                    if a >= 0, b >= 0, a < s, b < s, !seen[b * s + a], px[b * s + a] == ink { seen[b * s + a] = true; stack.append(b * s + a) } }
            }
            let area = Double(n) / Double(k * k), at = CGPoint(x: Double(sx) / Double(n * k) - 1, y: Double(sy) / Double(n * k) - 1)
            if intended.contains(where: { hypot($0.x - at.x, $0.y - at.y) < 0.5 }) { continue }
            let w = config.stroke, spot = String(format: "%.1f,%.1f area %.2f", at.x, at.y, area)
            if ink, area > 0.1, area < 1.2 * w * w { out.append(.init(glyph: name, kind: "speck", detail: spot)) }
            if !ink, area > 0.03, area < 0.3 { out.append(.init(glyph: name, kind: "pinhole", detail: spot)) }
        }
        return out
    }
}
