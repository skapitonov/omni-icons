import Foundation
import JavaScriptCore
import Testing
@testable import OmniIcons

private let library = OmniLibrary.shared

private let configs: [OmniConfig] = [
    .init(),
    .init { $0.variant = .solid; $0.accent = OmniColor(hex: "#ff5a36") },
    .init { $0.variant = .duotone; $0.stroke = 2.25; $0.roundness = 1.7; $0.balance = -0.6; $0.fill = OmniColor(hex: "#3366ff") },
    .init { $0.variant = .solid; $0.roundness = 0; $0.stroke = 1; $0.flip = .horizontal; $0.rotate = 15; $0.gap = 2; $0.intensity = 1.5; $0.speed = 0.8 },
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
        var animated = (cfg) => lib.icons.map((i) => toAnimatedSVG(lib, i, cfg));
        var show = (ops) => ops.map((o) => [o.part, o.mode, o.erase, o.paint, n3(o.alpha), n3(o.w || 0), n3(o.t0), n3(o.t1), o.d, o.clip ? o.clip.d : ""].join("|")).join("\\n");
        var moving = (cfg, f) => lib.icons.map((i) => { const n = (i.states || []).length;
          return show(resolve(i, n ? transitionPose(lib, i, restPose(i, n - 1), 0, f * i.dur, true) : gesturePose(lib, i, f * i.dur, cfg.intensity), cfg)); });
        """)
    }

    func call(_ name: String, _ args: Any...) -> JSValue { js.objectForKeyedSubscript(name).call(withArguments: args) }

    func options(_ c: OmniConfig) -> [String: Any] {
        var o: [String: Any] = ["variant": c.variant.rawValue, "stroke": c.stroke, "detail": c.detail, "roundness": c.roundness, "smoothing": c.smoothing,
                                "balance": c.balance, "cap": c.cap.rawValue, "gap": c.gap, "fillOpacity": c.fillOpacity, "flip": c.flip.rawValue,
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
        let web = try WebEngine(), out = web.call("animated", web.options(configs[c])).toArray() as! [String]
        for (i, icon) in library.icons.enumerated() {
            let native = try #require(OmniSVG.animated(.init(icon.id), config: configs[c]))
            #expect(same(native, out[i]), "\(icon.id) config \(c)\n\(native)\n\(out[i])")
        }
    }

    @Test(arguments: [0.13, 0.37, 0.61, 0.88]) func everyFrame(_ f: Double) throws {
        let web = try WebEngine(), cfg = configs[3], out = web.call("moving", web.options(cfg), f).toArray() as! [String]
        for (i, icon) in library.icons.enumerated() {
            let pose = icon.states.map { Engine.transition(icon, from: Engine.rest(icon, state: $0.count - 1), to: 0, at: f * icon.dur, backward: true) }
                ?? Engine.gesture(icon, at: f * icon.dur, intensity: cfg.intensity)
            let native = text(Engine.resolve(icon, pose, cfg))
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

    @Test(arguments: library.categories.map(\.id), [OmniConfig.Variant.outline, .solid]) func isClean(_ category: String, _ variant: OmniConfig.Variant) {
        let config = OmniConfig { $0.variant = variant }
        for icon in library.icons where icon.cat == category { for state in 0..<(icon.states?.count ?? 1) {
            var audit = Audit(icon: icon, state: state, config: config)
            for f in audit.run() where !Self.intended.contains("\(f.glyph) \(f.kind)") {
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
