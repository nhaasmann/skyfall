import SwiftUI
import SkyfallSession

// ---------------------------------------------------------------------------
// The waveform — Skyfall's mark on the overlay: translucent white ribbons
// between two sound curves, pinched to a point at both ends. It is the voice
// meter: the ribbons follow the microphone (MicLevel's decibel mapping, fast
// attack, slow release) and drift faster while the person speaks.
//
// Muted: a flat gray line. Waiting for "Hey Skyfall": almost flat. Reduce
// Motion keeps the level response but drops the drift.
// ---------------------------------------------------------------------------

struct WaveformView: View {
    enum Activity: Equatable {
        /// Mic live: the ribbons follow the voice.
        case listening
        /// Mic live, but only "Hey Skyfall" counts, or a request that is
        /// paused: almost flat.
        case waiting
        /// A request is running: a steady drift.
        case working
        /// Skyfall talks. Its voice has no level here, so it swells by itself.
        case speaking
        /// The request is being stopped: small and dim.
        case stopping
        /// Mic off: flat and gray.
        case muted
        /// The folded bar and the banner: a bright line, still.
        case idle
    }

    var activity: Activity
    /// Raw microphone RMS (the `inputLevel` event).
    var rms: Double = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.skyfallSnapshotSurface) private var snapshotSurface
    @Environment(\.waveformTime) private var fixedTime
    @State private var motion = WaveMotion()
    /// A change of activity is on its way to a shape that then stands still.
    @State private var settling = false

    private var level: Double {
        activity == .listening || activity == .waiting ? MicLevel.display(rms: rms) : 0
    }

    private var isPaused: Bool {
        if settling { return false }
        switch activity {
        case .idle, .muted: return true
        // Without drift there is only the level to follow, and silence, once
        // it is reached, looks the same in every frame.
        case .waiting: return level == 0 && motion.isAtRest
        case .listening, .working, .speaking, .stopping: return reduceMotion && level == 0 && motion.isAtRest
        }
    }

    var body: some View {
        Group {
            if snapshotSurface {
                canvas(WaveMotion.settled(activity, level: level, time: fixedTime))
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: isPaused)) { timeline in
                    canvas(motion.step(to: timeline.date, activity: activity, level: level, drift: !reduceMotion))
                }
                .task(id: activity) {
                    settling = true
                    try? await Task.sleep(for: .seconds(WaveMotion.settleTime))
                    if !Task.isCancelled { settling = false }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func canvas(_ frame: WaveFrame) -> some View {
        Canvas { context, size in WaveRenderer.draw(frame, in: context, size: size) }
    }
}

extension EnvironmentValues {
    /// Seconds into the drift, for pictures: they must not depend on a clock.
    @Entry var waveformTime: Double = 0
}

/// One frame's parameters.
struct WaveFrame: Equatable {
    /// Of the ribbons, as a fraction of half the height.
    var amplitude: Double
    /// Waves along the line; more of them look busier.
    var cycles: Double
    /// 1 is white.
    var brightness: Double
    /// How far the ribbons have drifted, radians.
    var phase: Double = 0
}

/// Smooths the level and the change from one activity to the next, and adds up
/// the drift. A reference type held in @State: updating it does not invalidate
/// the view; the timeline drives the redraws.
@MainActor
final class WaveMotion {
    /// After this long a new activity has its own shape.
    static let settleTime = 1.0

    private var level = 0.0
    private var frame: WaveFrame?
    private var time = 0.0
    private var last: Date?

    private(set) var isAtRest = false

    /// The shape an activity comes to, `time` seconds into it.
    static func shape(_ activity: WaveformView.Activity, level: Double, time: Double) -> WaveFrame {
        switch activity {
        case .idle: WaveFrame(amplitude: 0, cycles: 1, brightness: 0.72)
        case .muted: WaveFrame(amplitude: 0, cycles: 1, brightness: 0.29)
        case .waiting: WaveFrame(amplitude: 0.075 + 0.14 * level, cycles: 1, brightness: 0.52 + 0.3 * level)
        case .listening: WaveFrame(amplitude: 0.24 + 0.6 * level, cycles: 1, brightness: 0.6 + 0.4 * level)
        case .working: WaveFrame(amplitude: 0.5 + 0.05 * sin(time * 2.4), cycles: 1.45, brightness: 0.9)
        case .speaking:
            // Two rates that never meet: it does not look like a loop.
            WaveFrame(amplitude: 0.62 + 0.12 * sin(time * 3.1) + 0.07 * sin(time * 7.3), cycles: 1, brightness: 1)
        case .stopping: WaveFrame(amplitude: 0.2, cycles: 1, brightness: 0.36)
        }
    }

    private static func speed(_ activity: WaveformView.Activity, level: Double) -> Double {
        switch activity {
        case .idle, .muted: 0
        case .waiting: 0.5
        case .listening: 0.8 + 3.4 * level
        case .working: 2.2
        case .speaking: 2.6
        case .stopping: 0.8
        }
    }

    /// For a picture: the shape itself, without the way there.
    static func settled(_ activity: WaveformView.Activity, level: Double, time: Double) -> WaveFrame {
        var frame = shape(activity, level: level, time: time)
        frame.phase = time * speed(activity, level: level)
        return frame
    }

    func step(to date: Date, activity: WaveformView.Activity, level target: Double, drift: Bool) -> WaveFrame {
        let dt = last.map { min(0.1, max(0, date.timeIntervalSince($0))) } ?? 0
        last = date
        // Fast attack, slow release: syllables pop, pauses settle.
        level += (target - level) * (1 - exp(-(target > level ? 22 : 5) * dt))
        if drift { time += dt }
        let goal = Self.shape(activity, level: level, time: time)
        guard var next = frame else {
            frame = goal
            return goal
        }
        let share = 1 - exp(-14 * dt)
        next.amplitude += (goal.amplitude - next.amplitude) * share
        next.cycles += (goal.cycles - next.cycles) * share
        next.brightness += (goal.brightness - next.brightness) * share
        if drift { next.phase += dt * Self.speed(activity, level: level) }
        isAtRest = abs(level - target) < 0.005 && abs(goal.amplitude - next.amplitude) < 0.005
        frame = next
        return next
    }
}

/// Whether someone is speaking, from the level alone. It takes a clear voice
/// for a moment to begin and a longer pause to end, so the bar does not move
/// with every syllable or with a door that closes.
struct VoicePresence {
    static let begins = 0.42
    static let ends = 0.25
    static let attack: TimeInterval = 0.12
    static let release: TimeInterval = 1.1

    private(set) var isPresent = false
    /// Since when the level says the opposite of `isPresent`.
    private var changingSince: Date?

    /// `level` as `MicLevel` displays it, 0 to 1.
    mutating func hear(_ level: Double, at now: Date = Date()) {
        guard isPresent ? level < Self.ends : level >= Self.begins else {
            changingSince = nil
            return
        }
        let since = changingSince ?? now
        changingSince = since
        guard now.timeIntervalSince(since) >= (isPresent ? Self.release : Self.attack) else { return }
        isPresent.toggle()
        changingSince = nil
    }

    /// Nobody listens any more.
    mutating func reset() { self = VoicePresence() }
}

enum WaveRenderer {
    /// A sine with its crest at `crest` (0 to 1 along the line).
    private struct Curve {
        var crest: Double
        var cycles: Double
        /// Negative: the crest points down.
        var height: Double
    }

    /// The film between two curves. The outer one is its bright edge.
    private struct Ribbon {
        var edge: Curve
        var inner: Curve
        /// How fast it drifts; different for each, so the shape keeps changing.
        var drift: Double
        /// Of the edge at its brightest place, `glint`; it fades to both sides.
        var light: Double
        var glint: Double
        var density: Double
    }

    private static let ribbons = [
        // Two behind, hardly more than haze.
        Ribbon(edge: Curve(crest: 0.27, cycles: 0.95, height: 0.60), inner: Curve(crest: 0.40, cycles: 1.1, height: 0.10),
               drift: 0.7, light: 0.20, glint: 0.2, density: 0.20),
        Ribbon(edge: Curve(crest: 0.70, cycles: 1.40, height: -0.66), inner: Curve(crest: 0.58, cycles: 1.2, height: -0.10),
               drift: -1.1, light: 0.32, glint: 0.86, density: 0.42),
        // Three in front.
        Ribbon(edge: Curve(crest: 0.41, cycles: 1.20, height: -0.98), inner: Curve(crest: 0.52, cycles: 1.3, height: -0.30),
               drift: 0.9, light: 0.40, glint: 0.34, density: 0.58),
        Ribbon(edge: Curve(crest: 0.46, cycles: 1.10, height: 0.98), inner: Curve(crest: 0.40, cycles: 1.4, height: 0.10),
               drift: 1.0, light: 0.85, glint: 0.28, density: 0.50),
        Ribbon(edge: Curve(crest: 0.66, cycles: 1.25, height: 1.06), inner: Curve(crest: 0.55, cycles: 1.4, height: 0.24),
               drift: -0.8, light: 1.0, glint: 0.72, density: 0.58),
    ]
    /// The thread through the middle that they all wind around.
    private static let thread = Curve(crest: 0.36, cycles: 1.7, height: 0.24)
    private static let steps = 72
    private static let films = 6

    static func draw(_ frame: WaveFrame, in context: GraphicsContext, size: CGSize) {
        guard size.width > 1, size.height > 1 else { return }
        var context = context
        context.opacity = frame.brightness

        // The line itself, a little fuller in the middle; all there is when flat.
        let calm = max(0, 1 - frame.amplitude / 0.12)
        if calm > 0 { context.fill(spindle(size), with: light(calm, at: 0.5, reach: 0.42, floor: 0.35, size)) }
        guard frame.amplitude > 0.01 else { return }

        // A soft line: a thin one on a faint wide one.
        func glow(_ line: Path, _ alpha: Double, at place: Double, reach: Double, floor: Double) {
            context.stroke(line, with: light(alpha * 0.2, at: place, reach: reach, floor: floor, size), lineWidth: 2.1)
            context.stroke(
                line, with: light(alpha * 0.85, at: place, reach: reach, floor: floor, size), lineWidth: 0.6 + 0.35 * alpha)
        }

        for ribbon in ribbons {
            let edge = heights(ribbon.edge, frame, drift: ribbon.drift)
            let inner = heights(ribbon.inner, frame, drift: ribbon.drift * 0.8)
            // Films on films, each reaching further from the bright edge: the
            // ribbon is dense there and thin where it ends.
            for layer in 1...films {
                let reach = pow(Double(layer) / Double(films), 1.3)
                let back = zip(edge, inner).map { $0 + ($1 - $0) * reach }
                let film = outline(points(edge, size) + points(back, size).reversed())
                context.fill(film, with: .color(.white.opacity(ribbon.density / Double(films))))
            }
            glow(path(edge, size), ribbon.light, at: ribbon.glint, reach: 0.30, floor: 0.12)
        }
        glow(path(heights(thread, frame, drift: 0.6), size), 0.8, at: 0.4, reach: 0.5, floor: 0.55)
    }

    /// White that is brightest at `place` and fades to `floor` of that.
    private static func light(
        _ alpha: Double, at place: Double, reach: Double, floor: Double, _ size: CGSize
    ) -> GraphicsContext.Shading {
        let stops = (0...12).map { step in
            let at = Double(step) / 12
            let glow = exp(-pow((at - place) / reach, 2))
            return Gradient.Stop(color: .white.opacity(alpha * (floor + (1 - floor) * glow)), location: at)
        }
        return .linearGradient(Gradient(stops: stops), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
    }

    private static func spindle(_ size: CGSize) -> Path {
        let half = { (place: Double) in 0.4 + 0.45 * sin(.pi * place) }
        let places = (0...steps).map { Double($0) / Double(steps) }
        return outline(
            places.map { CGPoint(x: size.width * $0, y: size.height / 2 - half($0)) }
                + places.reversed().map { CGPoint(x: size.width * $0, y: size.height / 2 + half($0)) }
        )
    }

    private static func outline(_ points: [CGPoint]) -> Path {
        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        return path
    }

    /// The curve's height at each step, from -1 to 1 of half the height.
    private static func heights(_ curve: Curve, _ frame: WaveFrame, drift: Double) -> [Double] {
        (0...steps).map { step in
            let place = Double(step) / Double(steps)
            // Busier waves also keep more of the line flat at both ends.
            let pinch = pow(sin(.pi * place), 0.9 + frame.cycles * 0.7)
            let angle = 2 * .pi * curve.cycles * frame.cycles * (place - curve.crest) + frame.phase * drift
            return cos(angle) * curve.height * pinch * frame.amplitude
        }
    }

    private static func points(_ heights: [Double], _ size: CGSize) -> [CGPoint] {
        heights.enumerated().map { step, height in
            CGPoint(x: size.width * Double(step) / Double(steps), y: size.height / 2 * (1 - height))
        }
    }

    private static func path(_ heights: [Double], _ size: CGSize) -> Path {
        var path = Path()
        path.addLines(points(heights, size))
        return path
    }
}
