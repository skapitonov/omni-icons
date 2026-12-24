import Foundation
import JavaScriptCore
import Observation
import Testing
@testable import OmniIcons

private let library = OmniLibrary.shared

private let configs: [OmniConfig] = [
    .init(),
    .init { $0.variant = .solid; $0.accent = OmniColor(hex: "#ff5a36") },
    .init { $0.variant = .duotone; $0.stroke = 2.25; $0.roundness = 1.7; $0.balance = -0.6; $0.fill = OmniColor(hex: "#3366ff") },
    .init { $0.variant = .solid; $0.roundness = 0; $0.stroke = 1; $0.flip = .horizontal; $0.rotate = 15; $0.gap = 2; $0.intensity = 1.5; $0.speed = 0.8 },
    .init { $0.mono = 1; $0.cut = 1; $0.accent = OmniColor(hex: "#ff5a36") },
    .init { $0.variant = .duotone; $0.mono = 0.45; $0.cut = 0.5; $0.roundness = 1.4; $0.balance = 0.5; $0.stroke = 2; $0.rotate = -10 },
    .init { $0.serif = 1; $0.accent = OmniColor(hex: "#ff5a36") },
    .init { $0.variant = .solid; $0.serif = 0.4; $0.mono = 0.3; $0.stroke = 2; $0.detail = 0.7; $0.balance = -0.3 },
]

/// The web engine, running in JavaScriptCore.
private final class WebEngine {
    let js = JSContext()!

    init() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appending(path: "web/engine.js"), encoding: .utf8)
            .replacingOccurrences(of: #"(?m)^export \{.*\};$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?m)^export "#, with: "", options: .regularExpression)
        let data = try String(contentsOf: root.appending(path: "Sources/OmniIcons/Resources/omni-icons.json"), encoding: .utf8)
        js.exceptionHandler = { _, e in Issue.record("JavaScript: \(e?.toString() ?? "?")") }
        js.evaluateScript(source)
        js.evaluateScript("var lib = \(data);")
        js.evaluateScript("""
        var statics = (cfg) => lib.icons.map((i) => (i.states || [0]).map((_, s) => toSVG(i, s, cfg)));
        var animated = (cfg) => lib.icons.map((i) => (i.solo ? i.states : [0]).map((_, s) => toAnimatedSVG(lib, i, cfg, { state: s })));
        var show = (ops) => ops.map((o) => [o.part, o.mode, o.erase, o.paint, n3(o.alpha), n3(o.w || 0), n3(o.t0), n3(o.t1), o.d, o.clip ? o.clip.d : ""].join("|")).join("\\n");
        var moving = (cfg, f) => lib.icons.map((i) => { const n = (i.states || []).length;
          const own = i.solo ? show(resolve(i, gesturePose(lib, i, f * i.solo, cfg.intensity, 1), cfg)) : "";
          return own + show(resolve(i, n ? transitionPose(lib, i, restPose(i, n - 1), 0, f * i.dur, true) : gesturePose(lib, i, f * i.dur, cfg.intensity), cfg)); });
        """)
    }

    func call(_ name: String, _ args: Any...) -> JSValue { js.objectForKeyedSubscript(name).call(withArguments: args) }

    func options(_ c: OmniConfig) -> [String: Any] {
        var o: [String: Any] = ["variant": c.variant.rawValue, "stroke": c.stroke, "detail": c.detail, "roundness": c.roundness, "smoothing": c.smoothing,
                                "balance": c.balance, "mono": c.mono, "cut": c.cut, "serif": c.serif, "cap": c.cap.rawValue, "gap": c.gap, "fillOpacity": c.fillOpacity, "flip": c.flip.rawValue,
                                "rotate": c.rotate, "speed": c.speed, "intensity": c.intensity]
        if let a = c.accent { o["accent"] = a.hex }
        if let f = c.fill { o["fill"] = f.hex }
        return o
    }
}

/// Equal text, with numbers allowed to differ in the last printed digit.
private func same(_ a: String, _ b: String) -> Bool {
    if a == b { return true }
    func split(_ s: String) -> (shape: String, numbers: [Double]) {
        var shape = "", numbers: [Double] = [], run = ""
        func flush() { if let v = Double(run) { numbers.append(v); shape += "#" } else { shape += run }; run = "" }
        for c in s { if c.isNumber || c == "." || c == "-" { run.append(c) } else { flush(); shape.append(c) } }
        flush()
        return (shape, numbers)
    }
    let (x, y) = (split(a), split(b))
    return x.shape == y.shape && zip(x.numbers, y.numbers).allSatisfy { abs($0 - $1) < 0.0025 }
}

private func text(_ ops: [PaintOp]) -> String {
    ops.map { o in
        let paint = switch o.paint { case .color: "color"; case .accent: "accent"; case .fill: "fill" }
        return [o.part, o.mode == .fill ? "fill" : "stroke", "\(o.erase)", paint, OmniSVG.n(o.alpha), OmniSVG.n(o.width), OmniSVG.n(o.t0), OmniSVG.n(o.t1), OmniSVG.data(o.path), o.clip.map { OmniSVG.data($0.path) } ?? ""].joined(separator: "|")
    }.joined(separator: "\n")
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock(); private var on = false
    var value: Bool { lock.withLock { on } }
    func set() { lock.withLock { on = true } }
}

@Suite struct Parity {
    @Test(arguments: configs.indices) func staticSVG(_ c: Int) throws {
        let web = try WebEngine(), out = web.call("statics", web.options(configs[c])).toArray() as! [[String]]
        for (i, icon) in library.icons.enumerated() {
            for (s, name) in (icon.states ?? [icon.id]).enumerated() {
                let native = try #require(OmniSVG.string(.init(name), config: configs[c]))
                #expect(same(native, out[i][s]), "\(name) config \(c)\n\(native)\n\(out[i][s])")
            }
        }
    }

    @Test(arguments: configs.indices) func animatedSVG(_ c: Int) throws {
        let web = try WebEngine(), out = web.call("animated", web.options(configs[c])).toArray() as! [[String]]
        for (i, icon) in library.icons.enumerated() {
            for (s, name) in (icon.solo == nil ? [icon.id] : icon.states!).enumerated() {
                let native = try #require(OmniSVG.animated(.init(name), config: configs[c]))
                #expect(same(native, out[i][s]), "\(name) config \(c)\n\(native)\n\(out[i][s])")
            }
        }
    }

    @Test(arguments: [0.13, 0.37, 0.61, 0.88], [3, 5, 6]) func everyFrame(_ f: Double, _ c: Int) throws {
        let web = try WebEngine(), cfg = configs[c], out = web.call("moving", web.options(cfg), f).toArray() as! [String]
        for (i, icon) in library.icons.enumerated() {
            let pose = icon.states.map { Engine.transition(icon, from: Engine.rest(icon, state: $0.count - 1), to: 0, at: f * icon.dur, backward: true) }
                ?? Engine.gesture(icon, at: f * icon.dur, intensity: cfg.intensity)
            let own = icon.solo.map { text(Engine.resolve(icon, Engine.gesture(icon, state: 1, at: f * $0, intensity: cfg.intensity), cfg)) } ?? ""
            let native = own + text(Engine.resolve(icon, pose, cfg))
            #expect(same(native, out[i]), "\(icon.id) at \(f)\n\(native)\n--\n\(out[i])")
        }
    }
}

@Suite struct Icons {
    /// The last moving frame must already look like the still icon, or it would jump when the gesture ends.
    @Test func gesturesLandOnRest() {
        for icon in library.icons where icon.states == nil {
            let still = raster(icon, nil), landed = raster(icon, icon.dur - 0.01)
            let changed = zip(still, landed).filter { abs(Int($0) - Int($1)) > 40 }.count
            #expect(changed < 6, "\(icon.id): \(changed) pixels differ")
        }
    }

    /// Something visible must happen, or the motion is not doing its job.
    @Test func everyIconMoves() {
        for icon in library.icons {
            let still = raster(icon, nil)
            let most = stride(from: 0.1, through: 0.9, by: 0.1).map { f in zip(still, raster(icon, f * icon.dur)).filter { abs(Int($0) - Int($1)) > 60 }.count }.max()!
            #expect(most > 12, "\(icon.id): at most \(most) pixels change")
        }
    }

    /// A straight arrow moves the way it points: it never turns, never drifts sideways, and does go forward. Arrows that go round are exempt.
    @Test func arrowsAreDirectional() {
        let round: Set<String> = ["refresh", "rotate-left", "rotate-right"], sharp = OmniConfig { $0.roundness = 0 }
        var seen = 0
        for icon in library.icons where !round.contains(icon.id) && (icon.states == nil || icon.solo != nil) && (icon.cat == "arrows" || icon.id.hasSuffix("download") || icon.id.hasSuffix("upload")) {
            for state in 0..<(icon.states?.count ?? 1) {
                /// Tip and heading of every open three-point line that is shaped like an arrowhead.
                func heads(_ ms: Double?) -> [String: (tip: CGPoint, way: CGVector)] {
                    let pose = ms.map { Engine.gesture(icon, state: state, at: $0) } ?? Engine.rest(icon, state: state)
                    var out: [String: (tip: CGPoint, way: CGVector)] = [:]
                    for op in Engine.resolve(icon, pose, sharp) where op.mode == .stroke && op.alpha > 0.05 {
                        var runs: [[CGPoint]] = []
                        for s in op.path { switch s { case .move(let p): runs.append([p]); case .line(let p): runs[runs.count - 1].append(p); default: runs[runs.count - 1] += [.zero, .zero, .zero] } }
                        for (i, r) in runs.enumerated() where r.count == 3 {
                            let u = CGVector(dx: r[0].x - r[1].x, dy: r[0].y - r[1].y), v = CGVector(dx: r[2].x - r[1].x, dy: r[2].y - r[1].y)
                            let a = hypot(u.dx, u.dy), b = hypot(v.dx, v.dy), c = (u.dx * v.dx + u.dy * v.dy) / (a * b), l = hypot(u.dx + v.dx, u.dy + v.dy)
                            if ms == nil, abs(a - b) > 0.4 || a < 2 || c < -0.37 || c > 0.57 { continue }
                            out["\(op.part)\(i)"] = (r[1], CGVector(dx: -(u.dx + v.dx) / l, dy: -(u.dy + v.dy) / l))
                        }
                    }
                    return out
                }
                for (part, rest) in heads(nil) where part.dropLast() != "c" || icon.cat == "arrows" { // `c` is the folded corner of a page
                    seen += 1
                    var ahead = 0.0, aside = 0.0, turn = 0.0
                    for f in 1..<40 {
                        guard let now = heads(icon.playDuration * Double(f) / 40)[part] else { continue }
                        let d = CGVector(dx: now.tip.x - rest.tip.x, dy: now.tip.y - rest.tip.y), w = rest.way
                        ahead = max(ahead, d.dx * w.dx + d.dy * w.dy); aside = max(aside, abs(d.dx * w.dy - d.dy * w.dx)); turn = max(turn, abs(now.way.dx * w.dy - now.way.dy * w.dx))
                    }
                    #expect(turn < 0.03 && aside < 0.35 && ahead > 0.4, "\(icon.states?[state] ?? icon.id) \(part): ahead \(ahead), aside \(aside), turn \(turn)")
                }
            }
        }
        #expect(seen > 40)
    }

    @Test func morphsReturnExactly() {
        for icon in library.icons {
            guard let n = icon.states?.count else { continue }
            for s in 0..<n {
                let to = (s + 1) % n
                let end = Engine.transition(icon, from: Engine.rest(icon, state: s), to: to, at: icon.dur, backward: false)
                #expect(same(text(Engine.resolve(icon, end, .init())), text(Engine.resolve(icon, Engine.rest(icon, state: to), .init()))), "\(icon.id) \(s) to \(to)")
            }
        }
    }

    @Test func lookup() throws {
        #expect(OmniLibrary.shared.find(.pause)?.icon.id == "play-pause")
        #expect(OmniLibrary.shared.find(.pause)?.state == 1)
        #expect(OmniLibrary.shared.find("nope") == nil)
        #expect(OmniLibrary.shared.search("cinema snack").map(\.id) == ["popcorn"])
        // The obvious icon comes first, whatever else happens to contain the letters.
        for (query, first) in [("lock", "lock"), ("unlock", "lock"), ("pause", "play-pause"), ("home", "home"), ("mail", "mail-state"), ("arrow", "arrow"), ("user", "user"), ("search", "search-close")] {
            #expect(OmniLibrary.shared.search(query).first?.id == first, "\(query)")
        }
        #expect(!OmniLibrary.shared.search("lock").contains { ["clock", "xylophone"].contains($0.id) })
        #expect(OmniColor(hex: "#ff5a36")?.hex == "#ff5a36")
        let c = configs[2]
        #expect(try JSONDecoder().decode(OmniConfig.self, from: JSONEncoder().encode(c)) == c)
    }

    /// An idle view must redraw when its name changes to another icon, or to another state with Reduce Motion on.
    @Test @MainActor func playerAnnouncesChangesWithoutMotion() async {
        for (from, to) in [(OmniIconName.menu, OmniIconName("towel")), (.play, .pause)] {
            let player = OmniPlayer()
            player.show(from, config: .init(), reduceMotion: true)
            let changed = LockedFlag()
            withObservationTracking { _ = player.icon; _ = player.pose(.init(), at: .now) } onChange: { changed.set() }
            player.show(to, config: .init(), reduceMotion: true)
            #expect(changed.value, "\(from.rawValue) to \(to.rawValue)")
        }
    }

    @Test func swiftNamesMatchTheGeneratedConstants() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appending(path: "Sources/OmniIcons/OmniIconName+Generated.swift"), encoding: .utf8)
        for name in library.icons.flatMap({ [$0.id] + ($0.states ?? []) }) {
            #expect(source.contains("static let \(OmniIconName(name).swiftName) = OmniIconName(\"\(name)\")"))
        }
    }

    @Test func flattenedPathsAreFilled() {
        for icon in library.icons.prefix(40) {
            let box = OmniSVG.flattenedPath(.init(icon.id))?.boundingBoxOfPath ?? .zero
            #expect(box.width > 6 && box.maxX < 24.5 && box.minX > -0.5, "\(icon.id): \(box)")
        }
    }

    private func raster(_ icon: OmniIconData, _ ms: Double?) -> [UInt8] {
        let s = 48, ctx = CGContext(data: nil, width: s, height: s, bitsPerComponent: 8, bytesPerRow: s, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
        icon.draw(in: ctx, rect: CGRect(x: 0, y: 0, width: s, height: s), at: ms, foreground: CGColor(gray: 0, alpha: 1))
        return Array(UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: s * s))
    }
}

/// Every icon is watched at 60 frames a second, in every style: nothing may blink, jump or leave its canvas, and nothing may barely move.
@Suite struct Motion {
    /// Moves that are sudden on purpose: a spinner that steps, a marker that hits a wall, lines that trade places while they scroll.
    static let intended: Set<String> = ["spinner jump", "loop-section jump", "context-window jump"]
    static let looks: [OmniConfig] = [.init(), .init { $0.roundness = 0; $0.stroke = 2.5 }, .init { $0.roundness = 2; $0.stroke = 1; $0.balance = 0.8 },
                                        .init { $0.mono = 1 }, .init { $0.mono = 1; $0.cut = 1 }, .init { $0.mono = 0.5 },
                                        .init { $0.serif = 1 }, .init { $0.serif = 0.5 }]

    @Test(arguments: [OmniConfig.Variant.outline, .duotone, .solid], looks.indices) func isSmooth(_ variant: OmniConfig.Variant, _ look: Int) async {
        var config = Self.looks[look]; config.variant = variant
        let flaws = await withTaskGroup(of: [String].self) { group in
            for (icon, state, changing) in library.icons.flatMap({ i in i.solo == nil ? [(i, 0, false)] : [(i, 0, false), (i, 1, false), (i, 0, true)] }) { group.addTask { [config] in
                let audit = MotionAudit(icon, config, state: state, changing: changing)
                var out = audit.findings().filter { !Self.intended.contains("\($0.glyph) \($0.kind)") && !Self.intended.contains("\(icon.id) \($0.kind)") }.map { "\($0.glyph): \($0.kind), \($0.detail), \(config.variant) serif \(config.serif) mono \(config.mono)" }
                if audit.reach < 22 { out.append("\(icon.id): barely moves, \(Int(audit.reach)) px") }
                return out
            } }
            return await group.reduce(into: []) { $0 += $1 }
        }
        for flaw in flaws.sorted() { Issue.record("\(flaw)") }
    }

    /// The detector has to be able to fail. This is how most gestures began in 1.2: the part vanishes in the first frame, then fades in.
    @Test func catchesABlink() throws {
        let json = #"{"id":"x","title":"","cat":"","tags":[],"about":"","dur":400,"tracks":[{"p":["a"],"k":"o","t":[[0,0,"l"],[400,1,"l"]]}],"parts":[{"id":"a","role":"line","g":[{"v":[[4,12,0],[20,12,0]]}]}]}"#
        let audit = MotionAudit(try JSONDecoder().decode(OmniIconData.self, from: Data(json.utf8)), .init())
        #expect(audit.findings().contains { $0.kind == "blink" })
    }
}

/// Nothing in a drawing may look like a mistake: no doubled strokes, stubs, specks, pinholes or hairline gaps.
@Suite struct Drawing {
    /// Joins that measure as flaws but are drawn on purpose.
    static let intended: Set<String> = [
        "butterfly doubled", "door-closed doubled", "eyedropper doubled", "tent doubled", "typography doubled", // parts that share an edge
        "guitar stub", "flower stub",                                                                          // the neck runs into the sound hole, the stem passes its leaf
        "speaker speck", "language speck",                                                                     // a small tweeter, the counter of the A
        "test-tube stub", "file-zip speck", "book-lock speck", "cloud-lock speck", "document-lock speck", "folder-lock speck", "clipboard-lock speck", "shield-lock speck", "comment-lock speck", // a rim, and the opening of a small shackle
        "neural-network hairline",                                                                             // edges that meet in a node
    ]
    /// The same for the mono master, which boxes round things in: spokes, straps and sprinkles sit closer, and a crossing leaves a small opening.
    static let intendedInMono: Set<String> = [
        "ai-search hairline", "archery pinhole", "banana pinhole", "bluetooth-off doubled", "bug-fix stub", "camera-flip hairline", "care stub", "ferris-wheel hairline", "ferris-wheel pinhole",
        "git-merge doubled", "hand-coins stub", "passport doubled", "planet speck", "scale-object hairline", "taco pinhole", "taco stub", "target stub", "telescope doubled", "tent pinhole",
        "treble-clef pinhole", "whale doubled",
    ]

    /// The same for the serif axis: strokes too short for a serif become small wedges, and thick strokes leave slivers where lines cross.
    static let intendedInSerif: Set<String> = [
        "atom pinhole", "bitcoin doubled", "bluetooth-off speck", "chart-bar stub", "donut pinhole", "ferris-wheel pinhole", "file-csv stub", "file-pdf pinhole", "motion-path hairline", "panel-right-open speck",
        "planet speck", "screwdriver hairline", "sidebar-open speck", "solar-panel speck", "taxi hairline", "tractor doubled", "turntable hairline", "wifi-off speck", "wind-turbine pinhole", "wristband pinhole",
    ]

    @Test(arguments: library.categories.map(\.id), [OmniConfig { _ in }, .init { $0.variant = .solid }, .init { $0.mono = 1 }, .init { $0.mono = 1; $0.cut = 1 }, .init { $0.serif = 1 }]) func isClean(_ category: String, _ config: OmniConfig) {
        for icon in library.icons where icon.cat == category { for state in 0..<(icon.states?.count ?? 1) {
            var audit = Audit(icon: icon, state: state, config: config)
            for f in audit.run() where !Self.intended.contains("\(f.glyph) \(f.kind)") && !(config.mono > 0 && Self.intendedInMono.contains("\(f.glyph) \(f.kind)")) && !(config.serif > 0 && Self.intendedInSerif.contains("\(f.glyph) \(f.kind)")) {
                if f.kind == "hairline", let gap = f.detail.split(separator: " ").last.flatMap({ Double($0) }), gap >= 0.2 { continue }
                Issue.record("\(f.glyph): \(f.kind), \(f.detail)")
            }
        } }
    }

    /// The detector has to be able to fail. This is the cursor as it shipped in 1.1, with one click mark on top of another.
    @Test func catchesADoubledStroke() throws {
        let json = #"{"id":"x","title":"","cat":"","tags":[],"about":"","dur":1,"tracks":[],"parts":[{"id":"a","role":"line","g":[{"v":[[3.25,6.75,0],[2.5,6.75,0]]}]},{"id":"b","role":"line","g":[{"v":[[2.75,6.25,0],[3.75,6.25,0]]}]}]}"#
        var audit = Audit(icon: try JSONDecoder().decode(OmniIconData.self, from: Data(json.utf8)), state: 0, config: .init())
        #expect(audit.run().contains { $0.kind == "doubled" })
    }
}
