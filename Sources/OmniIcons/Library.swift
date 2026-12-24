import Foundation

/// The name of an icon, or of one state of a stateful icon (`.playPause`, `.pause`).
public struct OmniIconName: RawRepresentable, Hashable, Codable, Sendable, ExpressibleByStringLiteral {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { rawValue = value }

    /// The Swift constant for this name: "play-pause" is `playPause`.
    public var swiftName: String {
        let words = rawValue.split(separator: "-")
        let name = words.dropFirst().reduce(String(words.first ?? "")) { $0 + $1.prefix(1).uppercased() + $1.dropFirst() }
        if name.first?.isNumber == true { return "_" + name }
        return ["repeat", "import", "switch", "case", "default", "return", "in", "is", "as", "self", "init", "public", "extension", "func", "protocol", "subscript", "operator", "where", "while", "for", "if", "else", "do", "try", "catch", "throw", "class", "struct", "enum", "let", "var", "static", "break", "continue", "guard", "defer", "true", "false", "nil", "super", "any", "some"].contains(name) ? "`\(name)`" : name
    }
}

public struct OmniCategory: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    /// Essentials, Creative, Work or World.
    public let group: String
}

/// One icon: geometry with design corner radii, plus the motion that expresses what it does.
public final class OmniIconData: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    /// Category id.
    public let cat: String
    public let tags: [String]
    /// What the motion means, in one sentence.
    public let about: String
    public let states: [String]?
    /// Length of the gesture or the state change, in milliseconds.
    public let dur: Double
    /// Length of the gesture an icon with states performs without leaving its state, if it has one: an arrow moves the way it points.
    public let solo: Double?
    let parts: [Part]
    let tracks: [Track]
    /// How far the drawing is scaled to fill the cell all icons share when `mono` is 1.
    let cell: [Double]?

    /// Length of what `play` performs.
    public var playDuration: Double { solo ?? dur }

    /// One state of a set with its own gesture, as an icon by itself: the quarter turn goes into the drawing and into the motion.
    func turned(_ state: Int) -> OmniIconData { OmniIconData(self, state: state) }

    private init(_ icon: OmniIconData, state: Int) {
        func turn(_ id: String) -> (q: Int, at: [Double]) {
            guard let t = icon.tracks.first(where: { $0.v != nil && $0.k == .rot && $0.p.contains(id) }) else { return (0, [12, 12]) }
            return ((Int(t.v![state] / 90) % 4 + 4) % 4, t.at ?? [12, 12])
        }
        func spin(_ t: (q: Int, at: [Double]), _ x: Double, _ y: Double) -> [Double] {
            var a = x - t.at[0], b = y - t.at[1]
            for _ in 0..<t.q { (a, b) = (-b, a) }
            return [t.at[0] + a, t.at[1] + b]
        }
        id = icon.states?[state] ?? icon.id; title = icon.title; cat = icon.cat; tags = icon.tags; about = icon.about
        states = nil; solo = nil; dur = icon.playDuration; cell = icon.cell
        parts = icon.parts.map { p in
            let t = turn(p.id)
            func row(_ v: [Double]) -> [Double] { spin(t, v[0], v[1]) + [v[2]] }
            let g = p.g?.map { s in
                var s = s
                s.dot = s.dot.map(row)
                s.v = s.v?.map { v in v.count == 3 ? row(v) : spin(t, v[0], v[1]) + spin(t, v[2], v[3]) + spin(t, v[4], v[5]) }
                s.m = s.m?.map { m in m.count == 3 ? row(m) : stride(from: 0, to: m.count, by: 6).flatMap { [m[$0]] + spin(t, m[$0 + 1], m[$0 + 2]) + [m[$0 + 3]] + spin(t, m[$0 + 4], m[$0 + 5]) } }
                return s
            }
            return Part(id: p.id, role: p.role, accent: p.accent, halo: p.halo, hidden: p.hidden, thin: p.thin, clip: p.clip, inside: p.inside, g: g, gs: nil)
        }
        tracks = icon.tracks.filter { $0.g != nil }.map { t in
            let a = turn(t.p[0]), flip = t.k == .x && a.q > 1 || t.k == .y && (a.q == 1 || a.q == 2)
            let swap: [Property: Property] = [.x: .y, .y: .x, .sx: .sy, .sy: .sx], k = a.q % 2 == 0 ? t.k : swap[t.k] ?? t.k
            return Track(p: t.p, k: k, at: t.at.map { spin(a, $0[0], $0[1]) }, fix: t.fix, g: nil, t: flip ? t.t?.map { Key(ms: $0.ms, value: $0.value == 0 ? 0 : -$0.value, ease: $0.ease) } : t.t, v: nil, w: nil)
        }
    }

    public static func == (a: OmniIconData, b: OmniIconData) -> Bool { a === b }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    struct Part: Decodable, Sendable {
        let id: String, role: Role
        let accent, halo, hidden, thin: Int?
        let clip: Clip?
        /// Body this detail ends on; it is trimmed there when corners are softer than drawn.
        let inside: String?
        let g: [Sub]?
        let gs: [[Sub]]?

        enum CodingKeys: String, CodingKey { case id, role, accent, halo, hidden, thin, clip, inside = "in", g, gs }
    }

    enum Role: String, Decodable, Sendable { case body, line, detail, dot, pip, fill, glyph, tint }

    enum Clip: Decodable, Sendable {
        case part(String), rect([Double])
        init(from decoder: any Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) { self = .part(s) } else { self = .rect(try c.decode([Double].self)) }
        }
    }

    struct Sub: Decodable, Sendable {
        var z: Int?
        var v: [[Double]]?
        /// The mono master, one entry per entry of `v`; tools/mono.py explains the format.
        var m: [[Double]]?
        /// By how many caps each open end is pulled back, because it stops on another stroke.
        var t: [Double]?
        /// How large a serif each open end has room for.
        var e: [Double]?
        /// Its sides stay straight on the serif axis, because something runs along one of them.
        var q: Int?
        var dot: [Double]?
    }

    struct Key: Decodable, Sendable {
        let ms, value: Double, ease: String
        init(from decoder: any Decoder) throws {
            var c = try decoder.unkeyedContainer()
            ms = try c.decode(Double.self); value = try c.decode(Double.self); ease = try c.decode(String.self)
        }
        init(ms: Double, value: Double, ease: String) { self.ms = ms; self.value = value; self.ease = ease }
    }

    struct Window: Decodable, Sendable {
        let start, end: Double, ease: String
        init(from decoder: any Decoder) throws {
            var c = try decoder.unkeyedContainer()
            start = try c.decode(Double.self); end = try c.decode(Double.self); ease = try c.decode(String.self)
        }
        init(start: Double, end: Double, ease: String) { self.start = start; self.end = end; self.ease = ease }
    }

    enum Property: String, Decodable, Sendable {
        case x, y, rot, kx, ky, bx, by, s, sx, sy, o, trim, trim0, fill, w, d
        var rest: Double { switch self { case .x, .y, .rot, .kx, .ky, .bx, .by, .trim0, .fill, .d: 0; default: 1 } }
        var isTransform: Bool { switch self { case .x, .y, .rot, .kx, .ky, .s, .sx, .sy: true; default: false } }
        var isBend: Bool { self == .bx || self == .by }
    }

    struct Track: Decodable, Sendable {
        let p: [String], k: Property
        let at: [Double]?
        let fix: Int?
        /// Part of the gesture that leaves the state alone.
        let g: Int?
        let t: [Key]?      // gesture keyframes
        let v: [Double]?   // one value per state
        let w: Window?     // when the state change happens
    }
}

/// The compiled icon library.
public final class OmniLibrary: Sendable {
    public static let shared = OmniLibrary()

    public let icons: [OmniIconData]
    public let categories: [OmniCategory]
    public let version: String
    let eases: [String: [Double]]
    private let index: [String: (icon: Int, state: Int)]

    private struct File: Decodable {
        let version: String, eases: [String: [Double]], categories: [OmniCategory], icons: [OmniIconData]
    }

    private init() {
        guard let url = Bundle.module.url(forResource: "omni-icons", withExtension: "json"),
              let file = try? JSONDecoder().decode(File.self, from: Data(contentsOf: url))
        else { fatalError("omni-icons.json is missing or damaged; run python3 tools/build.py") }
        icons = file.icons; categories = file.categories; eases = file.eases; version = file.version
        var map: [String: (icon: Int, state: Int)] = [:]
        for (i, icon) in file.icons.enumerated() {
            map[icon.id] = (i, 0)
            for (s, name) in (icon.states ?? []).enumerated() { map[name] = (i, s) }
        }
        index = map
    }

    /// Looks up an icon by id or by state name.
    public func find(_ name: OmniIconName) -> (icon: OmniIconData, state: Int)? {
        index[name.rawValue].map { (icons[$0.icon], $0.state) }
    }

    /// Every word must match. Best matches come first: a whole word in the name, then the start of one, then search words.
    public func search(_ query: String) -> [OmniIconData] {
        let words = query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if words.isEmpty { return icons }
        return icons.enumerated().compactMap { i, icon -> (Int, Int, OmniIconData)? in
            let names = Self.tokens(([icon.id, icon.title] + (icon.states ?? [])).joined(separator: " ")), tags = Self.tokens(icon.tags.joined(separator: " ") + " " + icon.cat)
            var score = 0
            for w in words {
                if names.contains(w) { score += names.first == w ? 0 : 1 }
                else if names.contains(where: { $0.hasPrefix(w) }) { score += 2 }
                else if tags.contains(w) { score += 3 }
                else if tags.contains(where: { $0.hasPrefix(w) }) { score += 4 }
                else { return nil }
            }
            if ([icon.id] + (icon.states ?? [])).contains(words.joined(separator: "-")) { score -= 1 } // the exact name
            return (score, i, icon)
        }
        .sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }

    private static func tokens(_ s: String) -> [String] { s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
}
