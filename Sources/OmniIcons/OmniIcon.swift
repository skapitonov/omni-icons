import SwiftUI

extension CGPath {
    /// The part of the path from one fraction to another. Where `from` lies beyond `to`, everything but the stretch between them.
    func trimmed(_ from: Double, _ to: Double) -> CGPath {
        let path = Path(self)
        if from <= to { return path.trimmedPath(from: max(0, from), to: min(1, to)).cgPath }
        var both = path.trimmedPath(from: 0, to: max(0, to)); both.addPath(path.trimmedPath(from: min(1, from), to: 1))
        return both.cgPath
    }
}

/// When an icon performs its motion.
public enum OmniTrigger: String, CaseIterable, Codable, Sendable {
    /// Only when `playOn` changes, or when `name` changes to another state.
    case none
    case hover, tap, appear, loop
}

/// An animated, parametric icon. Sizes like an SF Symbol: set `.frame` or pass `size`, and color it with `.foregroundStyle`.
///
///     OmniIcon(.bell)
///     OmniIcon(isPlaying ? .pause : .play)          // morphs when the state flips
///     OmniIcon(.cart, playOn: itemCount)            // performs once per change
public struct OmniIcon: View {
    @Environment(\.omniConfig) private var inherited
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var player = OmniPlayer()

    private let name: OmniIconName
    private let size: CGFloat?
    private let config: OmniConfig?
    private let trigger: OmniTrigger
    private let playOn: AnyHashable?
    private let label: LocalizedStringKey?

    /// - Parameters:
    ///   - config: Overrides the config set with `.omniConfig(_:)`.
    ///   - label: Spoken by VoiceOver. Without one the icon is decorative and hidden from it.
    public init(_ name: OmniIconName, size: CGFloat? = 24, config: OmniConfig? = nil, trigger: OmniTrigger = .hover,
                playOn: (some Hashable)? = Int?.none, label: LocalizedStringKey? = nil) {
        self.name = name; self.size = size; self.config = config; self.trigger = trigger
        self.label = label
        if let playOn { self.playOn = AnyHashable(playOn) } else { self.playOn = nil }
    }

    public var body: some View {
        let cfg = config ?? inherited
        TimelineView(.animation(paused: !player.isPlaying)) { timeline in
            OmniCanvas(name: name, config: cfg, player: player, date: timeline.date)
        }
        .frame(width: size, height: size)
        .aspectRatio(1, contentMode: .fit)
        .contentShape(.rect)
        .modifier(HoverPlay(isEnabled: trigger == .hover, player: player, speed: cfg.speed))
        .modifier(TapPlay(isEnabled: trigger == .tap) { player.advance(config: cfg, reduceMotion: reduceMotion) })
        .onChange(of: name, initial: true) { _, new in player.show(new, config: cfg, reduceMotion: reduceMotion) }
        .onChange(of: playOn) { player.advance(config: cfg, reduceMotion: reduceMotion) }
        .task(id: LoopKey(trigger: trigger, name: name, speed: cfg.speed)) {
            guard trigger == .appear || trigger == .loop, !reduceMotion else { return }
            repeat {
                player.advance(config: cfg, reduceMotion: false)
                try? await Task.sleep(for: .milliseconds(player.duration / max(cfg.speed, 0.05) + 1100))
            } while trigger == .loop && !Task.isCancelled
        }
        .accessibilityElement()
        .accessibilityLabel(label.map { Text($0) } ?? Text(verbatim: ""))
        .accessibilityAddTraits(.isImage)
        .accessibilityHidden(label == nil)
    }

    private struct LoopKey: Hashable { let trigger: OmniTrigger, name: OmniIconName, speed: Double }
}

/// One still frame of an icon's motion, for scrubbing. `progress` runs 0...1; a stateful icon moves from its named state to the next.
public struct OmniIconFrame: View {
    @Environment(\.omniConfig) private var config
    private let name: OmniIconName
    private let progress: Double

    public init(_ name: OmniIconName, progress: Double) { self.name = name; self.progress = progress }

    public var body: some View {
        OmniPoseCanvas(icon: OmniLibrary.shared.find(name)?.icon, pose: pose, config: config)
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true)
    }

    private var pose: Pose? {
        guard let (icon, state) = OmniLibrary.shared.find(name) else { return nil }
        guard let n = icon.states?.count, icon.solo == nil else { return Engine.gesture(icon, state: state, at: progress * icon.playDuration, intensity: config.intensity) }
        let next = (state + 1) % n
        return Engine.transition(icon, from: Engine.rest(icon, state: state), to: next, at: progress * icon.dur, backward: next < state, intensity: config.intensity)
    }
}

public extension EnvironmentValues {
    /// The look of every `OmniIcon` below this point.
    @Entry var omniConfig = OmniConfig()
}

public extension View {
    /// Styles every `OmniIcon` in this view.
    func omniConfig(_ config: OmniConfig) -> some View { environment(\.omniConfig, config) }
    func omniConfig(_ edit: @escaping (inout OmniConfig) -> Void) -> some View { transformEnvironment(\.omniConfig, transform: edit) }
}

/// Owns the clock of one icon. The pose is a function of time, so a change of state can start from any frame.
@MainActor @Observable
final class OmniPlayer {
    private(set) var isPlaying = false
    // Observed, so an idle icon redraws when it is given another icon, or another state without motion.
    private(set) var icon: OmniIconData?
    private var state = 0
    @ObservationIgnored private var from: Pose?
    @ObservationIgnored private var backward = false
    @ObservationIgnored private var start = Date.distantPast
    @ObservationIgnored private var elapsed = 0.0
    @ObservationIgnored private var rate = 1.0
    @ObservationIgnored private var stop: Task<Void, Never>?

    var duration: Double { from == nil ? icon?.playDuration ?? 0 : icon?.dur ?? 0 }

    func show(_ name: OmniIconName, config: OmniConfig, reduceMotion: Bool) {
        guard let (next, target) = OmniLibrary.shared.find(name) else { icon = nil; return }
        if next === icon { move(to: target, config: config, reduceMotion: reduceMotion); return }
        stop?.cancel(); isPlaying = false; icon = next; state = target; from = nil
    }

    /// Plays the gesture, or moves a stateful icon without one to its next state.
    func advance(config: OmniConfig, reduceMotion: Bool) {
        guard let icon else { return }
        if let n = icon.states?.count, icon.solo == nil { move(to: (state + 1) % n, config: config, reduceMotion: reduceMotion); return }
        guard !isPlaying, !reduceMotion else { return }
        from = nil
        begin(config.speed)
    }

    private func move(to target: Int, config: OmniConfig, reduceMotion: Bool) {
        guard let icon, target != state, let n = icon.states?.count else { return }
        let current = pose(config, at: .now)
        backward = target < state && !(state == n - 1 && target == 0 && n > 2)
        state = target; from = reduceMotion ? nil : current
        if !reduceMotion { begin(config.speed) }
    }

    /// The pointer left: finish quickly rather than cutting the gesture off.
    func hurry(speed: Double) {
        guard isPlaying, from == nil else { return }
        elapsed = time(at: .now); start = .now; rate = speed * 2.2; scheduleStop()
    }

    private func begin(_ speed: Double) { elapsed = 0; start = .now; rate = max(speed, 0.05); isPlaying = true; scheduleStop() }

    private func time(at date: Date) -> Double { elapsed + max(0, date.timeIntervalSince(start)) * 1000 * rate }

    private func scheduleStop() {
        stop?.cancel()
        let left = (duration - elapsed) / rate
        stop = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(left + 20))
            guard !Task.isCancelled, let self else { return }
            isPlaying = false; from = nil
        }
    }

    func pose(_ config: OmniConfig, at date: Date) -> Pose {
        guard let icon else { return Pose(vals: [], geo: []) }
        guard isPlaying else { return Engine.rest(icon, state: state) }
        let ms = time(at: date)
        guard let from else { return Engine.gesture(icon, state: state, at: ms, intensity: config.intensity) }
        guard ms < icon.dur else { return Engine.rest(icon, state: state) }
        return Engine.transition(icon, from: from, to: state, at: ms, backward: backward, intensity: config.intensity)
    }
}

private struct OmniCanvas: View {
    let name: OmniIconName
    let config: OmniConfig
    let player: OmniPlayer
    let date: Date

    var body: some View {
        // Until onChange has told the player about a new icon, the rest pose comes straight from the name.
        let found = OmniLibrary.shared.find(name), isCurrent = player.icon != nil && player.icon === found?.icon
        let pose = isCurrent ? player.pose(config, at: date) : found.map { Engine.rest($0.icon, state: $0.state) }
        OmniPoseCanvas(icon: found?.icon, pose: pose, config: config)
    }
}

private struct OmniPoseCanvas: View {
    let icon: OmniIconData?
    let pose: Pose?
    let config: OmniConfig

    /// A canvas clips to its bounds, and a swing may pass the edge of the icon. So the canvas is larger than the icon.
    private static let bleed = 4.0

    var body: some View {
        GeometryReader { box in
            canvas.padding(-Self.bleed / Engine.grid * min(box.size.width, box.size.height))
        }
    }

    private var canvas: some View {
        Canvas { ctx, size in
            guard let icon, let pose else { return }
            let k = min(size.width, size.height) / (Engine.grid + 2 * Self.bleed)
            ctx.translateBy(x: (size.width - Engine.grid * k) / 2, y: (size.height - Engine.grid * k) / 2)
            ctx.scaleBy(x: k, y: k)
            ctx.concatenate(Engine.rootTransform(config))
            let ops = Engine.resolve(icon, pose, config).filter { $0.alpha > 0 }
            // The foreground style may be translucent (`.primary` is), and overlapping strokes would show it.
            // So draw its parts opaque, then tint the finished shape once.
            ctx.drawLayer { layer in
                for op in ops { layer.paint(op, config, op.erase || op.color(config) != nil ? nil : .color(.black)) }
                layer.blendMode = .sourceIn
                layer.fill(Path(CGRect(x: -24, y: -24, width: 72, height: 72)), with: .foreground)
            }
            if ops.contains(where: { $0.color(config) != nil }) {
                ctx.drawLayer { layer in
                    for op in ops { layer.paint(op, config, op.erase ? nil : op.color(config).map { .color($0.color) }) }
                }
            }
        }
    }
}

private extension PaintOp {
    /// The configured color, or nil where the foreground style applies.
    func color(_ c: OmniConfig) -> OmniColor? {
        switch paint { case .color: c.color; case .accent: c.accent ?? c.color; case .fill: c.fill ?? c.color }
    }
}

private extension GraphicsContext {
    /// Paints with `shade`, or cuts the shape out where there is none.
    func paint(_ op: PaintOp, _ c: OmniConfig, _ shade: Shading?) {
        var ctx = self
        if let clip = op.clip { ctx.clip(to: Path(CGPath.make(clip.path))) }
        ctx.blendMode = shade == nil ? .destinationOut : .normal
        ctx.opacity = op.alpha
        let shade = shade ?? .color(.black)
        var path = Path(CGPath.make(op.path))
        switch op.mode {
        case .fill: ctx.fill(path, with: shade, style: FillStyle(eoFill: true))
        case .stroke:
            if op.isDashed { path = Path(path.cgPath.trimmed(op.t0, op.t1)) }
            if op.nib { ctx.concatenate(Engine.nib(c.serif)) } // the path is in the space of the pen
            ctx.stroke(path, with: shade, style: StrokeStyle(lineWidth: op.width, lineCap: c.lineCap, lineJoin: c.lineJoin, miterLimit: 4))
        }
    }
}

private struct HoverPlay: ViewModifier {
    let isEnabled: Bool, player: OmniPlayer, speed: Double
    @Environment(\.omniConfig) private var config
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        #if os(watchOS) || os(tvOS)
        content
        #else
        content.onHover { inside in
            // A stateful icon shows app state, so a pointer passing over must not flip it.
            guard isEnabled, player.icon?.states == nil || player.icon?.solo != nil else { return }
            if inside { var c = config; c.speed = speed; player.advance(config: c, reduceMotion: reduceMotion) } else { player.hurry(speed: speed) }
        }
        #endif
    }
}

private struct TapPlay: ViewModifier {
    let isEnabled: Bool, action: () -> Void
    func body(content: Content) -> some View { content.gesture(TapGesture().onEnded(action), isEnabled: isEnabled) }
}

// MARK: - UIKit and AppKit

#if canImport(UIKit) && !os(watchOS)
import UIKit

public extension UIImage {
    /// A template image, so it takes the tint color unless `config.color` is set.
    static func omni(_ name: OmniIconName, size: CGFloat = 24, config: OmniConfig = .init()) -> UIImage? {
        guard let (icon, state) = OmniLibrary.shared.find(name) else { return nil }
        let image = UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image {
            icon.draw(in: $0.cgContext, rect: CGRect(x: 0, y: 0, width: size, height: size), state: state, config: config, foreground: UIColor.black.cgColor)
        }
        return image.withRenderingMode(config.color == nil && config.accent == nil && config.fill == nil ? .alwaysTemplate : .alwaysOriginal)
    }
}

/// `OmniIcon` for UIKit. Assign `name` to morph between states, call `play()` to perform.
public final class OmniIconView: UIView {
    public var name: OmniIconName { didSet { refresh() } }
    public var config: OmniConfig { didSet { refresh() } }
    private var plays = 0
    private let host: UIHostingController<AnyView>

    public init(_ name: OmniIconName, config: OmniConfig = .init()) {
        self.name = name; self.config = config; host = UIHostingController(rootView: AnyView(EmptyView()))
        super.init(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
        host.view.backgroundColor = .clear; host.view.frame = bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(host.view); refresh()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override var intrinsicContentSize: CGSize { CGSize(width: 24, height: 24) }
    public override func tintColorDidChange() { super.tintColorDidChange(); refresh() }
    public func play() { plays += 1; refresh() }

    private func refresh() {
        host.rootView = AnyView(OmniIcon(name, size: nil, config: config, trigger: .none, playOn: plays).foregroundStyle(Color(uiColor: tintColor)))
    }
}
#elseif canImport(AppKit)
import AppKit

public extension NSImage {
    /// A template image, so it follows the control's tint unless `config` sets colors.
    static func omni(_ name: OmniIconName, size: CGFloat = 24, config: OmniConfig = .init()) -> NSImage? {
        guard let (icon, state) = OmniLibrary.shared.find(name) else { return nil }
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            icon.draw(in: ctx, rect: rect, state: state, config: config, foreground: NSColor.black.cgColor)
            return true
        }
        image.isTemplate = config.color == nil && config.accent == nil && config.fill == nil
        return image
    }
}
#endif
