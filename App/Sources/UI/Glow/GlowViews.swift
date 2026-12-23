import AppKit
import SwiftUI

/// What the voice line is expressing.
enum GlowState: Equatable {
    case hidden
    case listening
    case working
    case success
    case attention
}

/// Cross-fades between states and smooths the microphone level into the line's energy.
///
/// Values are sampled by a `TimelineView` each frame, so nothing here is observed by SwiftUI;
/// that keeps state changes from triggering extra view updates.
@MainActor
final class GlowAnimator {
    struct Sample {
        var working: Double
        var success: Double
        var attention: Double
        var intensity: Double
    }

    private var from = Sample(working: 0, success: 0, attention: 0, intensity: 0)
    private var to = Sample(working: 0, success: 0, attention: 0, intensity: 0)
    private var start: TimeInterval = 0
    private(set) var state: GlowState = .hidden

    /// Smoothed voice energy (0 = silent, the line rests as a circle) and the scribble's
    /// phase, which runs faster while you speak.
    private(set) var energy: Double = 0
    private(set) var phase: Double = 0
    private var lastFrame: TimeInterval?

    static let duration: TimeInterval = 0.45

    func set(_ state: GlowState, at now: TimeInterval) {
        guard state != self.state else { return }
        from = sample(at: now)
        start = now
        self.state = state
        switch state {
        case .hidden: to = Sample(working: from.working, success: from.success, attention: from.attention, intensity: 0)
        case .listening: to = Sample(working: 0, success: 0, attention: 0, intensity: 1)
        case .working: to = Sample(working: 1, success: 0, attention: 0, intensity: 1)
        case .success: to = Sample(working: 0, success: 1, attention: 0, intensity: 1)
        case .attention: to = Sample(working: 0, success: 0, attention: 1, intensity: 1)
        }
    }

    func sample(at now: TimeInterval) -> Sample {
        let progress = min(max((now - start) / Self.duration, 0), 1)
        let eased = 1 - pow(1 - progress, 3)
        func lerp(_ a: Double, _ b: Double) -> Double { a + (b - a) * eased }
        return Sample(
            working: lerp(from.working, to.working),
            success: lerp(from.success, to.success),
            attention: lerp(from.attention, to.attention),
            intensity: lerp(from.intensity, to.intensity))
    }

    /// Advances energy and phase to `now`. Call once per frame.
    func advance(level: Double, at now: TimeInterval) {
        let dt = min(max(now - (lastFrame ?? now), 0), 0.1)
        lastFrame = now
        let target = state == .listening ? min(max((level - 0.03) * 2.6, 0), 1) : 0
        // Quick to respond to speech, slow to settle back into a circle.
        let rate = target > energy ? 10.0 : 2.4
        energy += (target - energy) * (1 - exp(-rate * dt))
        phase += dt * (0.5 + 1.3 * energy)
    }
}

// MARK: - Shapes

/// The shapes one continuous line moves through. Each maps s ∈ 0…1 to a point in the unit
/// disc (y up); the line morphs by blending the same s between shapes.
enum VoiceLineShapes {
    static let sampleCount = 220

    /// Rest: a circle, drawn clockwise from the top.
    static func circle(_ s: Double) -> CGPoint {
        CGPoint(x: sin(2 * .pi * s), y: cos(2 * .pi * s))
    }

    /// A drop with its point at the top.
    static func teardrop(_ s: Double) -> CGPoint {
        let t = 2 * .pi * s
        return CGPoint(x: 0.82 * sin(t) * sin(t / 2), y: 0.88 * cos(t) - 0.04)
    }

    /// Tall loops sweeping left to right, their peaks following the rim.
    static func zigzag(_ s: Double) -> CGPoint {
        let k = 3.5
        let x = -0.74 + 1.48 * s + 0.2 * sin(2 * .pi * k * s)
        let reach = 0.86 * (1 - x * x).squareRoot()
        return CGPoint(x: x, y: -reach * cos(2 * .pi * k * s))
    }

    /// A slinky of stacked ellipses, rising diagonally.
    static func coil(_ s: Double) -> CGPoint {
        let k = 5.5
        let cy = -0.58 + 1.16 * s
        let cx = -0.12 + 0.24 * s
        let rx = 0.74 * max(0.12, 1 - cy * cy).squareRoot()
        let p = CGPoint(x: cx + rx * cos(2 * .pi * k * s + .pi / 2), y: cy + 0.3 * sin(2 * .pi * k * s + .pi / 2))
        return rotate(p, by: -0.32)
    }

    /// A tilted figure eight, starting at the top.
    static func figureEight(_ s: Double) -> CGPoint {
        let t = 2 * .pi * s
        return rotate(CGPoint(x: 0.5 * sin(2 * t), y: 0.86 * cos(t)), by: 0.35)
    }

    /// A 3:2 Lissajous knot.
    static func knot(_ s: Double) -> CGPoint {
        let t = 2 * .pi * s
        return CGPoint(x: 0.8 * sin(3 * t + 0.5), y: 0.62 * cos(2 * t))
    }

    /// A loose hand-drawn scribble.
    static func scribble(_ s: Double) -> CGPoint {
        spline(scribblePoints, s)
    }

    private static let scribblePoints: [CGPoint] = [
        CGPoint(x: -0.62, y: -0.22), CGPoint(x: -0.2, y: 0.52), CGPoint(x: 0.34, y: 0.64), CGPoint(x: 0.62, y: 0.38),
        CGPoint(x: 0.22, y: 0.06), CGPoint(x: 0.56, y: -0.42), CGPoint(x: 0.02, y: -0.64), CGPoint(x: -0.52, y: -0.46),
        CGPoint(x: -0.28, y: -0.06),
    ]

    /// A Catmull-Rom curve through `points`, s ∈ 0…1.
    static func spline(_ points: [CGPoint], _ s: Double) -> CGPoint {
        let segments = Double(points.count - 1)
        let x = min(max(s, 0), 1) * segments
        let i = min(Int(x), points.count - 2)
        let t = x - Double(i)
        let p0 = points[max(i - 1, 0)], p1 = points[i], p2 = points[i + 1], p3 = points[min(i + 2, points.count - 1)]
        func blend(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
            0.5 * ((2 * b) + (-a + c) * t + (2 * a - 5 * b + 4 * c - d) * t * t + (-a + 3 * b - 3 * c + d) * t * t * t)
        }
        return CGPoint(x: blend(p0.x, p1.x, p2.x, p3.x), y: blend(p0.y, p1.y, p2.y, p3.y))
    }

    static let scribbles: [@Sendable (Double) -> CGPoint] = [teardrop, zigzag, coil, scribble, figureEight, knot]
    /// Open shapes that stay legible at menu bar size.
    static let simpleScribbles: [@Sendable (Double) -> CGPoint] = [teardrop, scribble, figureEight]

    /// A checkmark, for success.
    static func check(_ s: Double) -> CGPoint {
        let a = CGPoint(x: -0.44, y: 0.02), b = CGPoint(x: -0.13, y: -0.30), c = CGPoint(x: 0.47, y: 0.34)
        let first = hypot(b.x - a.x, b.y - a.y), second = hypot(c.x - b.x, c.y - b.y)
        let d = s * (first + second)
        if d < first { return mix(a, b, d / first) }
        return mix(b, c, (d - first) / second)
    }

    /// The stem of an exclamation mark, for problems (the dot is drawn separately).
    static func stem(_ s: Double) -> CGPoint {
        CGPoint(x: 0, y: 0.52 - 0.72 * s)
    }

    static func mix(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    static func rotate(_ p: CGPoint, by angle: Double) -> CGPoint {
        CGPoint(x: p.x * cos(angle) - p.y * sin(angle), y: p.x * sin(angle) + p.y * cos(angle))
    }

    /// The scribble at `phase`: each shape holds briefly, then flows into the next.
    static func scribbleShape(_ s: Double, phase: Double, shapes: [@Sendable (Double) -> CGPoint] = scribbles) -> CGPoint {
        let index = Int(floor(phase))
        let blend = smoothstep(0.35, 1.0, phase - floor(phase))
        let a = shapes[((index % shapes.count) + shapes.count) % shapes.count](s)
        let b = shapes[(((index + 1) % shapes.count) + shapes.count) % shapes.count](s)
        return mix(a, b, blend)
    }

    static func smoothstep(_ lower: Double, _ upper: Double, _ x: Double) -> Double {
        let t = min(max((x - lower) / (upper - lower), 0), 1)
        return t * t * (3 - 2 * t)
    }
}

extension VoiceLineShapes {
    /// The line's points in the unit disc (y up): the resting circle blended toward the
    /// scribble by `energy`, then toward the checkmark or exclamation stem by the state blend.
    static func points(
        phase: Double, energy: Double, sample: GlowAnimator.Sample, count: Int = sampleCount,
        shapes: [@Sendable (Double) -> CGPoint] = scribbles
    ) -> [CGPoint] {
        let settle = 1 - max(sample.working, sample.success, sample.attention)
        let energy = energy * settle
        return (0...count).map { i in
            let s = Double(i) / Double(count)
            var p = circle(s)
            if energy > 0.001 { p = mix(p, scribbleShape(s, phase: phase, shapes: shapes), energy) }
            if sample.success > 0.001 { p = mix(p, check(s), sample.success) }
            if sample.attention > 0.001 { p = mix(p, stem(s), sample.attention) }
            // Keep the line inside the ring.
            let r = hypot(p.x, p.y)
            return r > 1 ? CGPoint(x: p.x / r, y: p.y / r) : p
        }
    }
}

// MARK: - Views

/// Oria's voice line: a single white stroke inside a thin grey ring. It rests as a circle,
/// scribbles through loops and coils as you speak, spins as an arc while working, draws a
/// checkmark when text lands, and stands as an exclamation mark for problems.
struct VoiceLine: View {
    var phase: Double
    var time: Double
    var energy: Double
    var sample: GlowAnimator.Sample

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let lineWidth = max(1.4, side * 0.042)
            let ringRadius = side / 2 - lineWidth * 0.5
            let shapeRadius = ringRadius - lineWidth * 1.9

            let ring = Path(ellipseIn: CGRect(x: center.x - ringRadius, y: center.y - ringRadius, width: ringRadius * 2, height: ringRadius * 2))
            context.stroke(ring, with: .color(OriaTheme.ring.opacity(sample.intensity)), lineWidth: max(1, lineWidth * 0.7))

            var path = Path()
            // Fewer points for small sizes: 96 at HUD size, up to 220 for large orbs.
            let count = max(96, min(VoiceLineShapes.sampleCount, Int(side * 1.6)))
            let points = VoiceLineShapes.points(phase: phase, energy: energy, sample: sample, count: count)
            for (i, p) in points.enumerated() {
                let point = CGPoint(x: center.x + p.x * shapeRadius, y: center.y - p.y * shapeRadius)
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }

            let style = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
            let color = GraphicsContext.Shading.color(.white.opacity(sample.intensity))
            if sample.working > 0.001 {
                // A travelling arc: the circle, trimmed, rotating.
                let length = 1 - 0.7 * sample.working
                let head = (time * 0.85).truncatingRemainder(dividingBy: 1)
                let end = head + length
                context.stroke(path.trimmedPath(from: head, to: min(end, 1)), with: color, style: style)
                if end > 1 { context.stroke(path.trimmedPath(from: 0, to: end - 1), with: color, style: style) }
            } else {
                context.stroke(path, with: color, style: style)
            }

            if sample.attention > 0.01 {
                let dot = CGPoint(x: center.x, y: center.y + 0.52 * shapeRadius)
                let radius = lineWidth * 0.62 * sample.attention
                context.fill(Path(ellipseIn: CGRect(x: dot.x - radius, y: dot.y - radius, width: radius * 2, height: radius * 2)), with: color)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A self-animating voice line for branding (onboarding, About, Settings, popover): it rests
/// as a circle, then scribbles for a few seconds, like someone speaking.
///
/// Animates only while its window is actually on screen. SwiftUI keeps a `TimelineView`
/// ticking in windows that are closed (ordered out), minimised or covered, so visibility is
/// read from the window's occlusion state. A zero `level` is a still circle and never animates.
struct BrandOrb: View {
    var size: CGFloat
    /// Peak energy of the scribble (0 keeps it a still circle).
    var level: Double = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOnScreen = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !isOnScreen || level <= 0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 10_000)
            VoiceLine(
                phase: t * 1.6,
                time: t,
                energy: reduceMotion ? 0 : Self.speaking(at: t) * level,
                sample: .init(working: 0, success: 0, attention: 0, intensity: 1))
        }
        .frame(width: size, height: size)
        .background(WindowVisibilityReader(isOnScreen: $isOnScreen))
    }

    /// A 4.6 s loop: rest as a circle, speak for a while, settle again.
    static func speaking(at t: Double) -> Double {
        let c = t.truncatingRemainder(dividingBy: 4.6)
        if c < 1.3 { return 0 }
        if c < 1.65 { return VoiceLineShapes.smoothstep(1.3, 1.65, c) }
        if c < 4.0 { return 1 }
        return 1 - VoiceLineShapes.smoothstep(4.0, 4.6, c)
    }
}

/// Reports whether the hosting window is on screen: false when it is closed (ordered out),
/// minimised, on another Space or fully covered, so animations can pause.
struct WindowVisibilityReader: NSViewRepresentable {
    @Binding var isOnScreen: Bool

    func makeNSView(context: Context) -> VisibilityView {
        let view = VisibilityView()
        view.onChange = { visible in isOnScreen = visible }
        return view
    }

    func updateNSView(_ view: VisibilityView, context: Context) {
        view.onChange = { visible in isOnScreen = visible }
    }

    final class VisibilityView: NSView {
        var onChange: ((Bool) -> Void)?
        private var reported: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            if let window {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(windowChanged), name: NSWindow.didChangeOcclusionStateNotification, object: window)
            }
            windowChanged()
        }

        @objc private func windowChanged() {
            let visible = window.map { $0.isVisible && $0.occlusionState.contains(.visible) } ?? false
            guard visible != reported else { return }
            reported = visible
            // Never mutate SwiftUI state during a view update.
            DispatchQueue.main.async { [weak self] in self?.onChange?(visible) }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

#if DEBUG
    /// Development only: a large voice line for visual checks, optionally frozen at `time`.
    struct OrbLabView: View {
        var time: Double?
        var level: Double

        var body: some View {
            ZStack {
                OriaBackground()
                if let time {
                    VoiceLine(phase: time * 1.6, time: time, energy: level, sample: .init(working: 0, success: 0, attention: 0, intensity: 1))
                        .frame(width: 300, height: 300)
                } else {
                    BrandOrb(size: 300)
                }
            }
            .frame(width: 360, height: 360)
        }
    }
#endif
