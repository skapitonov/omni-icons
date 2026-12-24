import CoreGraphics
import Foundation
@testable import OmniIcons

/// Watches an icon at 60 frames a second and measures what an eye would trip over.
/// Frames cover the grid plus a 2-unit margin, at 2 pixels a unit; amounts are in fully inked pixels.
struct MotionAudit {
    struct Finding: Hashable { let glyph, kind, detail: String }
    static let side = 56, margin = 4, frame = 1000.0 / 60

    let icon: OmniIconData, config: OmniConfig, state: Int, changing: Bool
    /// How much of the picture differs from rest at the height of the motion.
    private(set) var reach = 0.0
    /// Ink at rest, and how much ink changes from each frame to the next.
    private(set) var ink = 0.0, steps: [Double] = [], outside = 0.0, outsideAt = 0.0
    var energy: Double { steps.reduce(0, +) }

    init(_ icon: OmniIconData, _ config: OmniConfig, state: Int = 0, changing: Bool = false) {
        self.icon = icon; self.config = config; self.state = state; self.changing = changing
        let length = changing ? icon.dur : icon.playDuration, stays = icon.states == nil || icon.solo != nil && !changing
        let n = Int((length / Self.frame).rounded(.up))
        var last = raster(nil)
        let rest = last
        ink = last.reduce(0) { $0 + Double($1) } / 255
        let restOutside = spill(last)
        for i in 1...n {
            let ms = Double(i) * Self.frame
            // The last frame is the still icon (or the next state), so a jump at the landing counts too.
            let next = i == n ? raster(stays ? nil : length) : raster(min(ms, length - 0.01))
            steps.append(zip(last, next).reduce(0) { $0 + Double(abs(Int($1.0) - Int($1.1))) } / 255)
            reach = max(reach, zip(rest, next).reduce(0) { $0 + Double(abs(Int($1.0) - Int($1.1))) } / 255)
            let s = spill(next) - restOutside
            if s > outside { outside = s; outsideAt = ms }
            last = next
        }
    }

    func findings() -> [Finding] {
        var out: [Finding] = []
        let name = icon.states?[state] ?? icon.id
        // A jump: one frame changes far more than the frames beside it.
        for i in steps.indices {
            let before = i > 0 ? steps[i - 1] : 0, after = i + 1 < steps.count ? steps[i + 1] : 0
            if steps[i] > max(12, ink * 0.1), steps[i] > 3 * max(before, after) {
                out.append(.init(glyph: name, kind: i == 0 ? "blink" : "jump", detail: "\(Int(steps[i])) of \(Int(ink)) px at \(Int(Double(i + 1) * Self.frame)) ms")); break
            }
        }
        if outside > 40 { out.append(.init(glyph: name, kind: "cut off", detail: "\(Int(outside)) px outside at \(Int(outsideAt)) ms")) }
        return out
    }

    private func spill(_ px: [UInt8]) -> Double {
        var sum = 0.0
        for y in 0..<Self.side { for x in 0..<Self.side where min(x, y) < Self.margin || max(x, y) >= Self.side - Self.margin { sum += Double(px[y * Self.side + x]) } }
        return sum / 255
    }

    func raster(_ ms: Double?) -> [UInt8] {
        let s = Self.side, ctx = CGContext(data: nil, width: s, height: s, bitsPerComponent: 8, bytesPerRow: s, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        icon.draw(in: ctx, rect: CGRect(x: Self.margin, y: Self.margin, width: s - 2 * Self.margin, height: s - 2 * Self.margin), state: state, at: ms, changing: changing, config: config, foreground: CGColor(gray: 1, alpha: 1))
        return Array(UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: s * s))
    }
}
