import SwiftUI

/// Everything about how an icon looks and moves. Lengths are on the 24-unit grid.
public struct OmniConfig: Hashable, Codable, Sendable {
    public enum Variant: String, CaseIterable, Codable, Sendable { case outline, duotone, solid }
    public enum Cap: String, CaseIterable, Codable, Sendable { case auto, round, square, butt }
    public enum Flip: String, CaseIterable, Codable, Sendable { case none, horizontal, vertical, both }

    public var variant: Variant = .outline
    public var stroke: Double = 1.5
    /// Weight of secondary strokes, as a fraction of `stroke`.
    public var detail: Double = 1
    /// 0 sharp, 1 as designed, 2 softest.
    public var roundness: Double = 1
    /// 0 circular corners, 1 continuous corners.
    public var smoothing: Double = 0.6
    /// Corner symmetry, -1...1. 0 is even; the ends round one diagonal and sharpen the other.
    public var balance: Double = 0
    /// 0 as drawn, 1 redrawn like a monospaced technical typeface: boxed curves, flat ends, one cell width.
    public var mono: Double = 0
    /// 0 as drawn, 1 as if written with a broad nib: thick and thin strokes, flared ends, pointed corners.
    public var serif: Double = 0
    /// 0 corners are round, 1 corners are cut off straight.
    public var cut: Double = 0
    public var cap: Cap = .auto
    /// Clearance cut around overlapping parts.
    public var gap: Double = 1.25
    public var fillOpacity: Double = 0.16
    public var flip: Flip = .none
    /// Degrees, clockwise.
    public var rotate: Double = 0
    public var speed: Double = 1
    /// 0 still, 1 as designed, 2 expressive.
    public var intensity: Double = 1
    /// nil uses the foreground style.
    public var color: OmniColor?
    /// Color of the part that moves; nil uses `color`.
    public var accent: OmniColor?
    /// Duotone fill; nil uses `color`.
    public var fill: OmniColor?

    public init() {}

    /// Settings missing from older data keep their defaults.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ path: WritableKeyPath<OmniConfig, T>) throws { if let v = try c.decodeIfPresent(T.self, forKey: key) { self[keyPath: path] = v } }
        try read(.variant, \.variant); try read(.cap, \.cap); try read(.flip, \.flip)
        try read(.stroke, \.stroke); try read(.detail, \.detail); try read(.roundness, \.roundness); try read(.smoothing, \.smoothing); try read(.balance, \.balance)
        try read(.mono, \.mono); try read(.serif, \.serif); try read(.cut, \.cut); try read(.gap, \.gap); try read(.fillOpacity, \.fillOpacity); try read(.rotate, \.rotate)
        try read(.speed, \.speed); try read(.intensity, \.intensity)
        color = try c.decodeIfPresent(OmniColor.self, forKey: .color); accent = try c.decodeIfPresent(OmniColor.self, forKey: .accent); fill = try c.decodeIfPresent(OmniColor.self, forKey: .fill)
    }

    /// `OmniConfig { $0.stroke = 2 }`
    public init(_ edit: (inout OmniConfig) -> Void) { edit(&self) }

    private var isFlat: Bool { roundness < 0.15 || mono >= 0.5 }
    var isSharp: Bool { isFlat || serif >= 0.5 }
    var lineCap: CGLineCap {
        switch cap { case .auto: isFlat ? .square : .round; case .round: .round; case .square: .square; case .butt: .butt }
    }
    var lineJoin: CGLineJoin { isSharp ? .miter : .round }
}

/// An sRGB color that survives encoding.
public struct OmniColor: Hashable, Codable, Sendable {
    public var red, green, blue, alpha: Double
    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red; self.green = green; self.blue = blue; self.alpha = alpha
    }

    /// "#RGB", "#RRGGBB" or "#RRGGBBAA".
    public init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces); if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        let n = s.count == 8 ? v : v << 8 | 0xFF
        self.init(red: Double(n >> 24 & 0xFF) / 255, green: Double(n >> 16 & 0xFF) / 255, blue: Double(n >> 8 & 0xFF) / 255, alpha: Double(n & 0xFF) / 255)
    }

    public var hex: String {
        let b = [red, green, blue].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        let s = String(format: "#%02x%02x%02x", b[0], b[1], b[2])
        return alpha < 0.999 ? s + String(format: "%02x", Int((alpha * 255).rounded())) : s
    }

    public var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
    public var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}
