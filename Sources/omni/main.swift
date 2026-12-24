import AppKit
import OmniIcons

// omni svg   --out DIR                         every glyph as outline, duotone, solid and animated SVG
// omni sheet --out FILE [--cat ID] [ids…]      contact sheet: icon at rest in three variants
// omni strip --out FILE [--cat ID] [ids…]      motion strip: frames across each gesture or state change
// Options: --size N  --variant V  --round N  --stroke N  --balance N  --mono N  --cut N  --serif N  --frames N  --accent HEX

let lib = OmniLibrary.shared
var args = Array(CommandLine.arguments.dropFirst())
let command = args.isEmpty ? "help" : args.removeFirst()
var opts: [String: String] = [:], ids: [String] = []
while !args.isEmpty {
    let a = args.removeFirst()
    if a.hasPrefix("--"), !args.isEmpty { opts[String(a.dropFirst(2))] = args.removeFirst() } else { ids.append(a) }
}
@MainActor func number(_ k: String, _ d: Double) -> Double { opts[k].flatMap(Double.init) ?? d }

var config = OmniConfig()
config.variant = opts["variant"].flatMap(OmniConfig.Variant.init) ?? .outline
config.roundness = number("round", 1); config.stroke = number("stroke", 1.5); config.balance = number("balance", 0)
config.mono = number("mono", 0); config.cut = number("cut", 0); config.serif = number("serif", 0)
config.accent = opts["accent"].flatMap(OmniColor.init(hex:))
let cats = opts["cat"]?.split(separator: ",").map(String.init)
let icons = lib.icons.filter { ids.isEmpty ? cats?.contains($0.cat) ?? true : ids.contains($0.id) }
if icons.isEmpty { print("no matching icons"); exit(1) }

@MainActor func png(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) {
    guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { print("cannot make an image of \(w)x\(h)"); exit(1) }
    ctx.setFillColor(.white); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
    draw(ctx)
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    let out = opts["out"] ?? "\(command).png"
    let url = URL(fileURLWithPath: out)
    do {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])!.write(to: url)
    } catch { print("cannot write \(out): \(error.localizedDescription)"); exit(1) }
    print("\(out)  \(w)x\(h)")
}
func label(_ s: String, _ x: Double, _ y: Double, _ ctx: CGContext) {
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.gray]))
    ctx.saveGState(); ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1); ctx.textPosition = CGPoint(x: x, y: y); CTLineDraw(line, ctx); ctx.restoreGState()
}
let ink = CGColor(red: 0.09, green: 0.09, blue: 0.11, alpha: 1)

switch command {
case "sheet":
    let s = number("size", 56), glyphs = icons.flatMap { i in (0..<max(1, i.states?.count ?? 1)).map { (i, $0) } }
    let all = opts["variant"] == nil, variants: [OmniConfig.Variant] = all ? [.outline, .duotone, .solid] : [config.variant]
    let cw = (s + 8) * Double(variants.count) + 14, ch = s + 24, cols = max(1, Int(number("width", 1400) / cw)), rows = (glyphs.count + cols - 1) / cols
    png(Int(cw) * cols, Int(ch) * rows) { ctx in
        for (n, (icon, state)) in glyphs.enumerated() {
            let x = Double(n % cols) * cw + 8, y = Double(n / cols) * ch + 4
            for (v, variant) in variants.enumerated() {
                var c = config; c.variant = variant
                icon.draw(in: ctx, rect: CGRect(x: x + Double(v) * (s + 8), y: y, width: s, height: s), state: state, config: c, foreground: ink)
            }
            label(icon.states?[state] ?? icon.id, x, y + s + 12, ctx)
        }
    }
case "strip":
    let s = number("size", 44), f = Int(number("frames", 14)), rowW = Double(f) * (s + 6) + 104, cols = Int(number("cols", 2)), h = s + 6
    png(Int(rowW) * cols, Int(h) * ((icons.count + cols - 1) / cols)) { ctx in
        for (n, icon) in icons.enumerated() {
            let ox = Double(n % cols) * rowW, y = Double(n / cols) * h + 3
            label(icon.id, ox + 4, y + s / 2, ctx)
            for k in 0..<f {
                icon.draw(in: ctx, rect: CGRect(x: ox + 100 + Double(k) * (s + 6), y: y, width: s, height: s), state: Int(number("state", 0)), at: Double(k) / Double(f - 1) * icon.playDuration, config: config, foreground: ink)
            }
        }
    }
case "svg":
    let out = URL(fileURLWithPath: opts["out"] ?? "svg")
    var count = 0
    func write(_ dir: String, _ name: String, _ text: String?) throws {
        guard let text else { return }
        let d = out.appending(path: dir); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try (text + "\n").write(to: d.appending(path: name + ".svg"), atomically: true, encoding: .utf8); count += 1
    }
    for icon in icons {
        for name in icon.states ?? [icon.id] {
            for v in OmniConfig.Variant.allCases { var c = config; c.variant = v; try write(v.rawValue, name, OmniSVG.string(.init(name), config: c)) }
        }
        for name in icon.solo == nil ? [icon.id] : icon.states ?? [] { try write("animated", name, OmniSVG.animated(.init(name), config: config)) }
    }
    print("\(count) files in \(out.path)")
default:
    print("usage: omni svg|sheet|strip --out PATH [--cat ID] [--variant outline|duotone|solid] [ids…]")
}
