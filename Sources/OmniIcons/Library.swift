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
    let parts: [Part]
    let tracks: [Track]
    /// How far the drawing is scaled to fill the cell all icons share when `mono` is 1.
    let cell: [Double]?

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
        var dot: [Double]?
    }

    struct Key: Decodable, Sendable {
        let ms, value: Double, ease: String
        init(from decoder: any Decoder) throws {
            var c = try decoder.unkeyedContainer()
            ms = try c.decode(Double.self); value = try c.decode(Double.self); ease = try c.decode(String.self)
        }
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
