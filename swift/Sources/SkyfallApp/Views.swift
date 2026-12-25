import AppKit
import SwiftUI
import SkyfallCore
import SkyfallL10n
import SkyfallSession
import SkyfallTheme

// ---------------------------------------------------------------------------
// The overlay views (docs/DESIGN-MONO.md)
//
// Every view reads a SessionSnapshot value, so the live app (folding events
// into a snapshot) and the snapshot harness (bench/gui/) drive the exact same
// views. White on near-black: what matters is white, the rest gray. Red is for
// errors and for "may act in every app" only.
// ---------------------------------------------------------------------------

/// The overlay's type sizes.
private enum MonoType {
    static let body = Font.system(size: 15)
    static let strong = Font.system(size: 14.5, weight: .semibold)
    static let small = Font.system(size: 13)
    static let step = Font.system(size: 12.5)
    /// Small text on something raised needs a little more light.
    static let detail = Color(white: 0.76)
}

// MARK: - Waveform on the bar

/// The waveform as Skyfall's mark on the bar and the folded pill: it follows
/// the microphone and says what goes on.
struct BarWaveView: View {
    @Environment(\.l10n) private var l10n
    /// Skyfall may act in every app without asking.
    let actsEverywhere: Bool
    let level: Double
    let muted: Bool
    var state: SessionState = .listening
    /// The person took over: the request stands still.
    var paused = false
    /// The bar is folded: the line stands still. Speech unfolds the bar.
    var folded: Bool = false
    var awaitsPhrase = false
    var width: CGFloat = BarMorph.waveSize.width

    var body: some View {
        WaveformView(activity: activity, rms: level)
            .frame(width: width, height: BarMorph.waveSize.height)
            .overlay(alignment: .topTrailing) {
                if actsEverywhere {
                    Circle()
                        .fill(Mono.warning)
                        .frame(width: 7, height: 7)
                        .offset(x: folded ? 1 : 3, y: folded ? 1 : 0)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(accessibilityLabel)
    }

    var activity: WaveformView.Activity {
        if paused { return .waiting }
        switch state {
        case .stopping: return .stopping
        case .acting: return .working
        case .speaking: return .speaking
        case .listening, .micMuted: break
        }
        if muted { return .muted }
        if folded { return .idle }
        return awaitsPhrase ? .waiting : .listening
    }

    var accessibilityLabel: String {
        var label = l10n.string("appName", table: .common)
        if actsEverywhere { label += l10n.string("icon.allApps", table: .session) }
        if muted {
            label += l10n.string("icon.muted", table: .session)
        } else if folded {
            label += l10n.string(awaitsPhrase ? "icon.waiting" : "icon.listening", table: .session)
        }
        return label
    }
}

// MARK: - Bar

/// The floating bottom bar. Folds to a pill when idle.
public struct SkyfallBarView: View {
    @Environment(\.l10n) private var l10n
    public var snapshot: SessionSnapshot
    /// Bring the target app/window forward (the ↗ arrow).
    public var onReveal: () -> Void = {}
    /// Resume a live plan paused by physical takeover (explicit action only).
    public var onResume: () -> Void = {}
    /// Undo the latest live action where the platform allows it.
    public var onUndo: () -> Void = {}
    /// Double-click on the waveform restores the default HUD spot.
    public var onResetPosition: () -> Void = {}
    /// Toggle microphone mute/unmute.
    public var onToggleMic: () -> Void = {}
    /// A request is being typed: the status line makes room for the field,
    /// which RequestFieldController lays over it.
    var typing = false
    /// A click on the folded bar: type a request.
    var onType: () -> Void = {}

    public init(
        snapshot: SessionSnapshot,
        onReveal: @escaping () -> Void = {}, onResume: @escaping () -> Void = {},
        onUndo: @escaping () -> Void = {}, onResetPosition: @escaping () -> Void = {},
        onToggleMic: @escaping () -> Void = {}
    ) {
        self.snapshot = snapshot
        self.onReveal = onReveal
        self.onResume = onResume
        self.onUndo = onUndo
        self.onResetPosition = onResetPosition
        self.onToggleMic = onToggleMic
    }

    /// What the person wants to see while nothing goes on.
    var idle = IdleBar.open
    /// Skyfall waits for "Hey Skyfall".
    var wakes = false
    /// Someone is speaking right now (see VoicePresence).
    var hearsVoice = false
    /// Skyfall reads an answer out loud right now.
    var speaksReply = false
    /// For measuring: the bar is as wide while someone speaks as before.
    var staysNarrow = false

    /// The waveform takes more of the bar while someone speaks. Only beside
    /// the state's own short word: anything longer needs its room, and so do
    /// the buttons, which would push the microphone out of the bar.
    var isWaveWide: Bool {
        guard !staysNarrow, !typing, snapshot.statusText == nil, snapshot.progress == nil,
              snapshot.undoOffer == nil, !snapshot.paused
        else { return false }
        switch shownState {
        case .speaking: return true
        // Speech that is not for Skyfall does not move anything.
        case .listening: return hearsVoice && !snapshot.awaitsPhrase
        case .acting, .stopping, .micMuted: return false
        }
    }

    /// Something goes on: a request, typing, speech.
    var isBusy: Bool {
        typing || snapshot.isActive() || snapshot.isAttending(wakes: wakes)
    }

    /// The bar has something to show; otherwise it folds to the pill.
    var isExpanded: Bool {
        if isBusy { return true }
        guard idle == .open else { return false }
        // On but not listening yet: starting. Folding for that moment would
        // only flicker.
        return snapshot.state == .listening || snapshot.micEnabled || snapshot.policy.actsEverywhere
    }

    public var body: some View {
        if isExpanded {
            let width = isWaveWide ? BarMorph.wideWave : BarMorph.waveSize.width
            content(mark: wave(width: width, l10n: l10n), l10n: l10n)
                .panelSurface(cornerRadius: BarMorph.cornerRadius)
        } else {
            FoldedBarView(state: snapshot.state)
                .onTapGesture(count: 2, perform: onResetPosition)
                .help(l10n.string("bar.drag", table: .session))
        }
    }

    /// The waveform, and what a click on it does. `area` is what takes the
    /// click: all of the pill while the bar is folded.
    func wave(
        folded: Bool = false, width: CGFloat = BarMorph.waveSize.width, area: CGSize? = nil, l10n: L10n
    ) -> some View {
        BarWaveView(
            actsEverywhere: snapshot.policy.actsEverywhere,
            level: snapshot.inputLevel,
            muted: !snapshot.micEnabled,
            state: shownState,
            paused: snapshot.paused,
            folded: folded,
            awaitsPhrase: snapshot.awaitsPhrase,
            width: width
        )
        .frame(width: area?.width, height: area?.height)
        .contentShape(Rectangle())
        // The folded bar opens on the first click; waiting for a second one
        // would make it feel slow.
        .onTapGesture(count: folded ? 1 : 2, perform: folded ? onType : onResetPosition)
        .help(l10n.string(folded ? foldedHelp : "bar.drag", table: .session))
        .accessibilityAddTraits(folded ? .isButton : [])
        .accessibilityAction { if folded { onType() } }
    }

    private var foldedHelp: String {
        guard snapshot.micEnabled else { return "bar.type.muted" }
        return snapshot.awaitsPhrase ? "bar.type.waiting" : "bar.type.listening"
    }

    /// The microphone is off and no request is running.
    private var canType: Bool {
        typing || (!snapshot.micEnabled && (snapshot.response != nil || !snapshot.isActive()))
    }

    /// Everything on the bar, without its surface.
    func content(mark: some View, l10n: L10n) -> some View {
        BarRow {
            HStack(spacing: 0) {
                mark
                    .padding(.trailing, BarMorph.spacing)

                // Status line + thin progress bar (only during an active request).
                Group {
                    if typing {
                        Color.clear.frame(minWidth: BarMorph.statusWidth, maxWidth: .infinity)
                    } else {
                        // Only an error may make the bar wider than it is.
                        CappedWidth(ideal: snapshot.statusIsError ? 360 : 190) {
                            VStack(alignment: .leading, spacing: 7) {
                                statusLine(l10n: l10n)
                                let isDone = snapshot.response != nil || snapshot.isActionDone
                                if !isDone, snapshot.progress != nil {
                                    ProgressBarView(progress: snapshot.progress)
                                        .frame(maxWidth: BarMorph.statusWidth)
                                        .frame(height: 2)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(minHeight: 46)
                .contentShape(Rectangle())
                // The field is only as high as its text; around it, and on what
                // is said while the microphone is off, a click means typing too.
                .onTapGesture(perform: onType)
                .allowsHitTesting(canType)

                HStack(spacing: 12) {
                    if snapshot.paused {
                        Button(action: onResume) { Text(l10n.string("resume", table: .common)) }
                            .buttonStyle(MonoButtonStyle(kind: .main))
                            .help(l10n.string("bar.resumeHelp", table: .session))
                            .accessibilityLabel(l10n.string("bar.resumeLabel", table: .session))
                    }

                    if let offer = snapshot.undoOffer {
                        let label = SessionDisplay(l10n).undo(offer)
                        Button(action: onUndo) {
                            HStack(spacing: 7) {
                                Image(systemName: "arrow.uturn.backward")
                                    .font(.system(size: 12, weight: .medium))
                                Text(offer.shortcut.map { l10n.format("bar.undoShortcut", table: .session, label, $0) } ?? label)
                                    .font(MonoType.body)
                                    .lineLimit(1)
                            }
                            .foregroundStyle(Mono.primary)
                            .fixedSize()
                            .frame(minHeight: 36)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(label)
                        .accessibilityLabel(label)
                    }

                    TargetChipView(
                        target: snapshot.target, nameWidth: typing ? 66 : 122, onReveal: onReveal
                    )
                }
                .fixedSize()
                .padding(.horizontal, 16)

                MicButtonView(isOn: snapshot.micEnabled, action: onToggleMic)
            }
            .padding(.leading, BarMorph.padding)
            .padding(.trailing, 14)
            .padding(.vertical, 10)
        }
    }

    private func statusLine(l10n: L10n) -> some View {
        let statusWords = statusWords(l10n: l10n)
        return Text(statusWords)
            .font(MonoType.body)
            .foregroundStyle(statusColor)
            // Errors can contain recovery instructions. Keep them readable
            // even when the microphone disables hit testing and tooltips.
            .lineLimit(snapshot.statusIsError ? nil : 3)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement()
            .accessibilityLabel(statusWords)
            .help(statusWords)
    }

    private var statusColor: Color {
        if snapshot.statusIsError { return Mono.warning }
        return snapshot.statusText == nil && shownState == .micMuted ? Mono.secondary : Mono.primary
    }

    private func statusWords(l10n: L10n) -> String {
        if let text = SessionDisplay(l10n).status(snapshot) { return text }
        let key = shownState == .listening && snapshot.awaitsPhrase ? "bar.wake" : "state." + shownState.rawValue
        return l10n.string(key, table: .session)
    }

    /// A running request keeps its own word while Skyfall talks.
    var shownState: SessionState {
        switch snapshot.state {
        case .listening, .micMuted:
            if speaksReply { return .speaking }
            return snapshot.micEnabled ? .listening : snapshot.state
        case .speaking, .acting, .stopping: return snapshot.state
        }
    }

    static func timerString(_ elapsed: TimeInterval, l10n: L10n = .english) -> String {
        let seconds = Int(elapsed)
        return l10n.format("bar.timer", table: .session, Int32(seconds / 60), Int32(seconds % 60))
    }
}

/// The bar: as wide as in the design, and wider only for what does not fit.
private struct BarRow: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let row = subviews.first else { return .zero }
        let width = max(BarMorph.barWidth, row.sizeThatFits(.unspecified).width)
        return CGSize(width: width, height: row.sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// One view that asks for no more than `ideal`, takes what it is given, and is
/// as high as it is at that width. A frame with a `maxWidth` takes the height
/// of the text on one line, and wrapped lines are cut off.
private struct CappedWidth: Layout {
    var ideal: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let width = proposal.width ?? min(ideal, view.sizeThatFits(.unspecified).width)
        return view.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

private struct MicButtonView: View {
    @Environment(\.l10n) private var l10n
    var isOn: Bool
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        let label = l10n.string(isOn ? "mute" : "unmute", table: .common)
        Button(action: action) {
            Image(systemName: isOn ? "mic" : "mic.slash")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(isOn ? Mono.primary : Mono.secondary)
                .frame(width: 35, height: 35)
                .background(Circle().fill(hovering ? Mono.track : Mono.raised))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// The overlay's text buttons; each is as wide as its words.
private struct MonoButtonStyle: ButtonStyle {
    enum Kind {
        case main, secondary, raised, quiet
    }

    var kind: Kind

    func makeBody(configuration: Configuration) -> some View { Face(kind: kind, configuration: configuration) }

    private struct Face: View {
        var kind: Kind
        var configuration: ButtonStyleConfiguration
        @State private var hovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Mono.controlRadius, style: .continuous)
            configuration.label
                .font(kind == .quiet ? MonoType.body : MonoType.strong)
                .foregroundStyle(ink)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, kind == .quiet ? 4 : MonoControl.sidePadding)
                .frame(height: MonoControl.height)
                .background(shape.fill(fill))
                .opacity(configuration.isPressed ? 0.75 : 1)
                .contentShape(shape)
                .onHover { hovering = $0 }
        }

        private var ink: Color {
            switch kind {
            case .main: Mono.onAccent
            case .secondary, .raised: Mono.primary
            case .quiet: hovering ? Mono.primary : MonoType.detail
            }
        }

        private var fill: Color {
            switch kind {
            case .main: Mono.accent.opacity(hovering ? 0.9 : 1)
            case .secondary: hovering ? Color(white: 0.35) : Mono.control
            case .raised: hovering ? Mono.track : Mono.raised
            case .quiet: .clear
            }
        }
    }
}

/// Every button with a surface, in SwiftUI or AppKit.
private enum MonoControl {
    static let height: CGFloat = 36
    static let sidePadding: CGFloat = 16
}

/// The live bar: folds to the pill and unfolds from it. The waveform is one
/// view throughout, so it slides and grows between its places while the surface
/// grows out of the pill around it.
struct FoldingBarView: View {
    static func animation(expanded: Bool, reduceMotion: Bool) -> Animation? {
        // No bounce: the surface would leave the panel and be cut off.
        reduceMotion ? nil : .smooth(duration: expanded ? 0.42 : 0.34)
    }

    var bar: SkyfallBarView
    var expanded: Bool
    /// The unfolded bar's size; the view fills it until it is folded.
    var barSize: CGSize
    /// Where the pill rests, in this view.
    var pillCenter: CGPoint
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        BarMorph(
            progress: expanded ? 1 : 0, widening: bar.isWaveWide ? 1 : 0,
            bar: bar, expanded: expanded, barSize: barSize, pillCenter: pillCenter
        )
        .animation(Self.animation(expanded: expanded, reduceMotion: reduceMotion), value: expanded)
        .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: bar.isWaveWide)
    }
}

/// The live bar's shadow, in the panel behind it, folding along with it.
struct FoldingBarShadow: View {
    var expanded: Bool
    var barSize: CGSize
    var pillCenter: CGPoint
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Morph(progress: expanded ? 1 : 0, barSize: barSize, pillCenter: pillCenter)
            .animation(FoldingBarView.animation(expanded: expanded, reduceMotion: reduceMotion), value: expanded)
    }

    struct Morph: View, Animatable {
        nonisolated var progress: Double
        var barSize: CGSize
        var pillCenter: CGPoint

        nonisolated var animatableData: Double {
            get { progress }
            set { progress = newValue }
        }

        var body: some View {
            let amount = min(1, max(0, progress))
            let rect = BarMorph.surface(amount, barSize: barSize, pillCenter: pillCenter)
            PanelShadow(cornerRadius: BarMorph.cornerRadius)
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
                .frame(width: barSize.width, height: barSize.height, alignment: .topLeading)
                .padding(PanelShadow.margin)
                .transaction { $0.animation = nil }
        }
    }
}

/// One moment between the pill (progress 0) and the bar (progress 1), and
/// between the narrow waveform (widening 0) and the wide one (widening 1).
struct BarMorph: View, Animatable {
    @Environment(\.l10n) private var l10n
    nonisolated static let barWidth: CGFloat = 600
    static let pillSize = CGSize(width: 83, height: 48)
    /// The waveform on the bar, while someone speaks, and on the pill.
    static let waveSize = CGSize(width: 92, height: 34)
    static let wideWave: CGFloat = 205
    static let pillWave: CGFloat = 58
    static let padding: CGFloat = 20
    static let spacing: CGFloat = 18
    /// The typed request, and the progress line.
    static let statusWidth: CGFloat = 240
    /// Where the status line starts, beside the narrow waveform.
    static let statusX = padding + waveSize.width + spacing
    /// Half the pill's height, so the same corners make its round ends.
    static let cornerRadius = Mono.panelRadius

    nonisolated var progress: Double
    nonisolated var widening: Double = 0
    var bar: SkyfallBarView
    var expanded: Bool
    var barSize: CGSize
    var pillCenter: CGPoint

    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(progress, widening) }
        set {
            progress = newValue.first
            widening = newValue.second
        }
    }

    private var amount: CGFloat { min(1, max(0, progress)) }

    private func between(_ folded: CGFloat, _ unfolded: CGFloat) -> CGFloat {
        folded + (unfolded - folded) * amount
    }

    var surface: CGRect { Self.surface(amount, barSize: barSize, pillCenter: pillCenter) }

    static func surface(_ amount: CGFloat, barSize: CGSize, pillCenter: CGPoint) -> CGRect {
        func between(_ folded: CGFloat, _ unfolded: CGFloat) -> CGFloat {
            folded + (unfolded - folded) * amount
        }
        let minX = between(pillCenter.x - pillSize.width / 2, 0)
        let maxX = between(pillCenter.x + pillSize.width / 2, barSize.width)
        let minY = between(pillCenter.y - pillSize.height / 2, 0)
        let maxY = between(pillCenter.y + pillSize.height / 2, barSize.height)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// The waveform's width on the unfolded bar.
    private var unfoldedWave: CGFloat {
        Self.waveSize.width + (Self.wideWave - Self.waveSize.width) * min(1, max(0, widening))
    }

    var waveWidth: CGFloat { between(Self.pillWave, unfoldedWave) }

    var waveCenter: CGPoint {
        CGPoint(
            x: between(pillCenter.x, Self.padding + unfoldedWave / 2),
            y: between(pillCenter.y, barSize.height / 2)
        )
    }

    var body: some View {
        let surface = surface
        ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: surface.width, height: surface.height)
                .panelSurface(cornerRadius: Self.cornerRadius)
                .offset(x: surface.minX, y: surface.minY)

            if amount > 0.001 {
                bar.content(mark: Color.clear.frame(width: unfoldedWave, height: Self.waveSize.height), l10n: l10n)
                    .frame(width: barSize.width, height: barSize.height)
                    // Along with the end of the waveform, which would slide
                    // over the text.
                    .offset(
                        x: waveCenter.x + waveWidth / 2 - Self.padding - unfoldedWave,
                        y: waveCenter.y - barSize.height / 2
                    )
                    .mask(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                            .frame(width: surface.width, height: surface.height)
                            .offset(x: surface.minX, y: surface.minY)
                    }
                    // In once there is room for it, out before the room goes.
                    .opacity(max(0, (amount - 0.35) / 0.65))
                    .allowsHitTesting(expanded)
                    .accessibilityHidden(!expanded)
            }
            bar.wave(
                folded: !expanded, width: waveWidth,
                area: CGSize(
                    width: between(Self.pillSize.width, unfoldedWave),
                    height: between(Self.pillSize.height, Self.waveSize.height)
                ),
                l10n: l10n
            )
            .position(waveCenter)
        }
        .frame(width: barSize.width, height: barSize.height, alignment: .topLeading)
        // Everything here follows `progress` and `widening`. A panel that
        // changes size in the same update moves the coordinates, and that must
        // not animate.
        .transaction { $0.animation = nil }
    }
}

/// The folded bar, still.
public struct FoldedBarView: View {
    @Environment(\.l10n) private var l10n
    public var state: SessionState

    public init(state: SessionState = .micMuted) {
        self.state = state
    }

    public var body: some View {
        WaveformView(activity: .idle)
            .frame(width: BarMorph.pillWave, height: BarMorph.waveSize.height)
            .frame(width: BarMorph.pillSize.width, height: BarMorph.pillSize.height)
            .panelSurface(cornerRadius: BarMorph.cornerRadius)
            .contentShape(Capsule())
            .accessibilityElement()
            .accessibilityLabel(l10n.string("appName", table: .common))
            .accessibilityValue(l10n.string(state == .listening ? "orb.listening" : "orb.idle", table: .session))
    }
}

private struct CloseButtonView: View {
    var help: String
    var onClose: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Mono.primary)
                .frame(width: 32, height: 32)
                .background(Circle().fill(hovering ? Mono.track : Mono.raised))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct StopButtonView: View {
    @Environment(\.l10n) private var l10n
    var onStop: () -> Void

    var body: some View {
        Button(action: onStop) { Text(l10n.string("stop", table: .common)) }
            .buttonStyle(MonoButtonStyle(kind: .raised))
            .help(l10n.string("stop.help", table: .session))
            .accessibilityLabel(l10n.string("stop.label", table: .session))
            .accessibilityHint(l10n.string("stop.hint", table: .session))
    }
}

// MARK: - Progress, target chip

struct ProgressBarView: View {
    @Environment(\.l10n) private var l10n
    var progress: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ProgressLine(filled: progress ?? 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: progress ?? 0)
            .accessibilityElement()
            .accessibilityLabel(l10n.string("progress.label", table: .session))
            .accessibilityValue(
                progress.map { l10n.format("progress.value", table: .session, Int64($0 * 100)) }
                    ?? l10n.string("progress.indeterminate", table: .session)
            )
    }
}

/// A thin line, white as far as it has come. Also the top of a step.
private struct ProgressLine: View {
    var filled: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Contrast.enabled ? Mono.secondary.opacity(0.6) : Mono.track)
                Capsule()
                    .fill(Mono.accent)
                    .frame(width: geo.size.width * max(0, min(1, filled)))
            }
        }
        .frame(height: 2)
    }
}

/// Target chip: the focused window's location or the app's name, and the ↗
/// arrow that brings that app forward (the only focus change Skyfall makes).
struct TargetChipView: View {
    @Environment(\.l10n) private var l10n
    var target: TargetInfo?
    /// A longer name is cut off, so that the bar keeps its width.
    var nameWidth: CGFloat = 122
    var onReveal: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "macwindow")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Mono.secondary)
                .accessibilityHidden(true)
                .padding(.trailing, 10)
            let title = target?.location ?? target?.appName ?? l10n.string("target.placeholder", table: .session)
            Text(title)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(Mono.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: nameWidth, alignment: .leading)
                .help(title)
            Button(action: onReveal) {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11))
                    .foregroundStyle(hovering ? Mono.primary : Mono.secondary)
                    .frame(width: 20, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .padding(.leading, 5)
            .accessibilityLabel(l10n.format(
                "target.reveal", table: .session, target?.appName ?? l10n.string("target.name", table: .session)
            ))
        }
        .padding(.leading, 15)
        .padding(.trailing, 10)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: Mono.controlRadius, style: .continuous).fill(Mono.raised))
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Card

/// The request card above the bar: the quote, what the request says or asks,
/// its steps, and the footer (undo, time, local model, stop).
public struct SkyfallCardView: View {
    @Environment(\.l10n) private var l10n
    public var snapshot: SessionSnapshot
    public var confirm: () -> Void = {}
    public var permit: (PermissionAnswer) -> Void = { _ in }
    public var answer: (Bool) -> Void = { _ in }
    public var cancel: () -> Void = {}
    public var undo: () -> Void = {}
    public var onStop: () -> Void = {}
    public var onClose: () -> Void = {}
    /// The text field covers the bar's status line: the card says it instead.
    var typing = false

    public init(
        snapshot: SessionSnapshot, confirm: @escaping () -> Void = {},
        permit: @escaping (PermissionAnswer) -> Void = { _ in },
        answer: @escaping (Bool) -> Void = { _ in },
        cancel: @escaping () -> Void = {}, undo: @escaping () -> Void = {},
        onStop: @escaping () -> Void = {}, onClose: @escaping () -> Void = {}
    ) {
        self.snapshot = snapshot
        self.onClose = onClose
        self.confirm = confirm
        self.permit = permit
        self.answer = answer
        self.cancel = cancel
        self.undo = undo
        self.onStop = onStop
    }

    public static let width: CGFloat = 600
    private static let spacing: CGFloat = 20

    private var liveHeight: CGFloat?

    public var body: some View {
        if let height = liveHeight {
            VStack(alignment: .leading, spacing: Self.spacing) {
                main
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
                    .clipped()
                footer
            }
            .modifier(CardPadding())
            .frame(height: max(0, height))
        } else {
            VStack(alignment: .leading, spacing: Self.spacing) {
                main
                footer
            }
            .modifier(CardPadding())
            .panelSurface(cornerRadius: CardShape.cornerRadius)
        }
    }

    /// The live card at `height`, on its way to its own: the footer stays at
    /// the bottom, and what does not fit yet comes out from behind it.
    func content(height: CGFloat) -> some View {
        // Return the view itself so SwiftUI installs its environment before
        // evaluating the live card, just as it does in the measuring host.
        var live = self
        live.liveHeight = height
        return live
    }

    private struct CardPadding: ViewModifier {
        func body(content: Content) -> some View {
            content
                .padding(.horizontal, 24)
                .padding(.top, 22)
                .padding(.bottom, 16)
                .frame(width: SkyfallCardView.width)
        }
    }

    private var closeHelp: String {
        snapshot.response == nil
            ? l10n.string("card.stopClose", table: .session)
            : l10n.string("close", table: .common)
    }

    var coveredStatus: String? {
        // The finished steps show that a request is done.
        typing && !snapshot.isActionDone ? snapshot.statusText : nil
    }

    /// Changes when a part comes or goes.
    private var parts: [String] {
        [
            snapshot.partialAnswer == nil ? "" : "answer",
            snapshot.proposedAction.map { "\($0.kind)" } ?? "",
            snapshot.permission == nil ? "" : "permission",
            coveredStatus ?? "",
            "\(snapshot.confirming) \(snapshot.shownOnly) \(snapshot.steps.isEmpty)",
        ]
    }

    private var main: some View {
        CardMain(parts: parts, spacing: Self.spacing) {
            // The request as a quote, and who asked if it was an agent.
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    if let agent = snapshot.requestedBy {
                        Text(l10n.format("card.askedBy", table: .session, agent))
                            .font(MonoType.small)
                            .foregroundStyle(Mono.secondary)
                    }
                    Text(l10n.format("card.quote", table: .session, snapshot.request?.text ?? ""))
                        .font(.system(size: 20))
                        .foregroundStyle(Mono.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: 32)
                .accessibilityElement()
                .accessibilityLabel(
                    snapshot.requestedBy.map { l10n.format("card.requestBy", table: .session, $0) }
                        ?? l10n.string("request", table: .common)
                )
                .accessibilityValue(snapshot.request?.text ?? "")
                Spacer(minLength: 0)
                CloseButtonView(help: closeHelp, onClose: onClose)
            }
            .cardPart(0)

            Group {
                if coveredStatus != nil, let status = SessionDisplay(l10n).status(snapshot) {
                    ActionBodyRow(
                        icon: snapshot.statusIsError ? "exclamationmark.triangle" : "info.circle",
                        text: status, isError: snapshot.statusIsError
                    )
                }

                // The proposed action's own body: the answer reply, the decline
                // reason, the clarification question. Point-borne kinds (click,
                // press, type, scroll, open) live on the pointer overlay.
                if let partial = snapshot.partialAnswer {
                    ActionBodyRow(icon: "text.bubble", text: partial)
                } else {
                    ActionBodyView(action: snapshot.proposedAction, answer: answer)
                }

                if let app = snapshot.permission {
                    PermissionStripView(
                        app: app, details: snapshot.confirmDetails, byAgent: snapshot.requestedBy != nil,
                        answer: permit
                    )
                } else if snapshot.confirming {
                    ConfirmStripView(
                        action: snapshot.proposedAction, details: snapshot.confirmDetails,
                        confirm: confirm, cancel: cancel
                    )
                } else if snapshot.shownOnly {
                    ActionBodyRow(
                        icon: "eye",
                        text: l10n.string(snapshot.policy == .showOnly ? "card.shownPolicy" : "card.shown", table: .session)
                    )
                }
            }
            .cardPart(1)
            .transition(.opacity)

            StepTrackerView(steps: snapshot.steps)
                .cardPart(2)
                .transition(.opacity)
        }
    }

    private var undoTitle: String {
        guard let offer = snapshot.undoOffer else { return l10n.string("card.undo", table: .session) }
        return l10n.format(
            "card.undoShortcut", table: .session, SessionDisplay(l10n).undo(offer),
            offer.shortcut ?? l10n.string("undo", table: .common)
        )
    }

    private var undoHelp: String {
        guard let offer = snapshot.undoOffer else { return l10n.string("card.noUndo", table: .session) }
        return l10n.format(
            "card.undoHelp", table: .session, SessionDisplay(l10n).undo(offer),
            offer.appName ?? l10n.string("spoken.app", table: .session)
        )
    }

    /// Undo (live actions where the platform allows it), how long the request
    /// has taken, where the model runs, and Stop.
    private var footer: some View {
        HStack(spacing: 0) {
            Button(action: undo) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 12, weight: .medium))
                    Text(undoTitle)
                        .font(MonoType.body)
                        .lineLimit(1)
                }
                .foregroundStyle(snapshot.undoOffer == nil ? Mono.secondary : Mono.primary)
                .frame(minHeight: MonoControl.height)
                .contentShape(Rectangle())
            }
            // A custom style draws the label as-is: `.disabled(true)`
            // still blocks clicks, keeps the help text and the AX state,
            // but the text does not dim further.
            .buttonStyle(UndoLinkButtonStyle())
            .disabled(snapshot.undoOffer == nil)
            .help(undoHelp)
            .accessibilityLabel(l10n.string("card.undo", table: .session))
            .accessibilityValue(
                snapshot.undoOffer.map(SessionDisplay(l10n).undo)
                    ?? l10n.string("card.undoDisabled", table: .session)
            )
            // Its name says what will be undone: the rest gives way first.
            .layoutPriority(1)

            // Action time: the request's elapsed time in the action
            // view's footer, labeled so a finished action's frozen value
            // reads as its duration. The card only shows while the
            // request is on screen, so the timer leaves with the card.
            if let elapsed = snapshot.elapsedSeconds() {
                let time = SkyfallBarView.timerString(elapsed, l10n: l10n)
                ViewThatFits(in: .horizontal) {
                    Text(verbatim: l10n.string("card.time", table: .session) + " " + time)
                    Text(verbatim: time)
                }
                .font(MonoType.small.monospacedDigit())
                .foregroundStyle(Mono.secondary)
                .lineLimit(1)
                .padding(.leading, 17)
                .accessibilityElement()
                .accessibilityLabel(l10n.format("card.duration", table: .session, Int64(elapsed)))
            }

            Spacer(minLength: 12)

            LocalModelBadgeView()
                .fixedSize()

            if snapshot.state == .acting || snapshot.state == .stopping || snapshot.paused {
                StopButtonView(onStop: onStop)
                    .padding(.leading, 16)
            }
        }
        .frame(minHeight: MonoControl.height)
        .cardPart(3)
    }
}

/// The parts of the card above its footer; one that comes or goes fades.
private struct CardMain<Content: View>: View {
    var parts: [String]
    var spacing: CGFloat
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: parts)
            // The card's own movement does not count as a change in here.
            .geometryGroup()
    }
}

/// Draws a disabled button's label as-is (no dimming), for the undo link.
private struct UndoLinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

/// The proposed action's body inside the card: the answer reply, the decline
/// reason, or the clarification question, with Yes/No when those answer it. Point-borne kinds show
/// nothing here (the pointer overlay carries them).
struct ActionBodyView: View {
    @Environment(\.l10n) private var l10n
    var action: ProposedAction?
    var answer: (Bool) -> Void

    var body: some View {
        switch action?.kind {
        case .some(.answer):
            ActionBodyRow(icon: "text.bubble", text: action?.text ?? "")
        case .some(.decline):
            ActionBodyRow(icon: "hand.raised", text: SessionDisplay(l10n).reason(action?.text ?? ""))
        case .some(.ask):
            let question = action?.question ?? ""
            StripView(
                symbol: "questionmark.circle", title: SessionDisplay(l10n).question(question),
                hasButtons: isYesNoQuestion(question)
            ) {
                EmptyView()
            } buttons: {
                Spacer(minLength: 0)
                Button(l10n.string("no", table: .common)) { answer(false) }
                    .buttonStyle(MonoButtonStyle(kind: .secondary))
                    .accessibilityLabel(l10n.string("answer.no", table: .session))
                Button(l10n.string("yes", table: .common)) { answer(true) }
                    .buttonStyle(MonoButtonStyle(kind: .main))
                    .accessibilityLabel(l10n.string("answer.yes", table: .session))
            }
        default:
            EmptyView()
        }
    }
}

/// One icon + text row of the action body.
private struct ActionBodyRow: View {
    var icon: String
    var text: String
    var isError = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(isError ? Mono.warning : Mono.secondary)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(text)
                .font(MonoType.body)
                .foregroundStyle(isError ? Mono.warning : Mono.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 20)
    }
}

/// What waits for an answer: a symbol, what it is about, and the buttons in a
/// row of their own, so long words never squeeze them.
private struct StripView<Details: View, Buttons: View>: View {
    var symbol: String
    var title: String
    var hasButtons = true
    @ViewBuilder var details: Details
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Mono.primary)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(MonoType.strong)
                        .foregroundStyle(Mono.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    details
                        .font(MonoType.small)
                        .foregroundStyle(MonoType.detail)
                }
                Spacer(minLength: 0)
            }
            if hasButtons { HStack(spacing: 8) { buttons } }
        }
        .padding(.top, 17)
        .padding([.horizontal, .bottom], 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Mono.stripRadius, style: .continuous).fill(Mono.raised))
    }
}

/// The confirmation strip: an irreversible action waits for an explicit
/// confirm, by a physical click.
struct ConfirmStripView: View {
    @Environment(\.l10n) private var l10n
    var action: ProposedAction?
    var details: ConfirmationDetails?
    var confirm: () -> Void
    var cancel: () -> Void

    private var confirmTitle: String {
        let display = SessionDisplay(l10n)
        if let details {
            return l10n.format("confirm.title", table: .session, display.summary(details))
        }
        let name = action?.label ?? action?.visionTarget ?? l10n.string("confirm.fallback", table: .session)
        switch action?.kind {
        case .key: return l10n.format("confirm.press", table: .session, action?.keys ?? "")
        case .type: return l10n.format("confirm.type", table: .session, action?.text ?? "")
        case .scroll: return l10n.format("confirm.scroll", table: .session, display.direction(action?.direction))
        case .open: return l10n.format("confirm.open", table: .session, action?.app ?? name)
        case .openURL: return l10n.format("confirm.open", table: .session, action?.label ?? name)
        default: return l10n.format("confirm.click", table: .session, name)
        }
    }

    var body: some View {
        StripView(symbol: "lock", title: confirmTitle) {
            if let doubt = details?.doubt {
                Text(SessionDisplay(l10n).reason(doubt))
                    .fixedSize(horizontal: false, vertical: true)
            }
        } buttons: {
            Spacer(minLength: 0)
            Button(l10n.string("cancel", table: .common), action: cancel)
                .buttonStyle(MonoButtonStyle(kind: .quiet))
                .accessibilityLabel(l10n.string("confirm.cancel", table: .session))
                .padding(.trailing, 8)
            HardwareConfirmControl(
                title: l10n.string("confirm", table: .common),
                label: l10n.string("confirm.button", table: .session), action: confirm
            )
        }
    }
}

/// "Let Skyfall click and type in Safari?": asked where the action is, so the
/// reason is on screen. Allowing takes a physical click, like Confirm.
struct PermissionStripView: View {
    @Environment(\.l10n) private var l10n
    var app: AppPermissionRequest
    var details: ConfirmationDetails?
    /// An agent asks: "always" is for the person's own requests.
    var byAgent = false
    var answer: (PermissionAnswer) -> Void

    var body: some View {
        StripView(symbol: "cursorarrow", title: SessionDisplay(l10n).permission(app)) {
            if let details {
                Text(SessionDisplay(l10n).next(details))
                    .lineLimit(1)
            }
            Text(l10n.string(byAgent ? "permission.agent" : "permission.personal", table: .session))
                .fixedSize(horizontal: false, vertical: true)
        } buttons: {
            Button(l10n.string("permission.show", table: .session)) { answer(.showOnly) }
                .buttonStyle(MonoButtonStyle(kind: .quiet))
            Spacer(minLength: 0)
            if app.bundleId != nil, !byAgent {
                HardwareConfirmControl(
                    title: l10n.string("permission.always", table: .session),
                    label: l10n.format("permission.alwaysIn", table: .session, app.name),
                    prominent: false, action: { answer(.always) }
                )
            }
            HardwareConfirmControl(
                title: byAgent ? l10n.string("allow", table: .common) : l10n.string("permission.once", table: .session),
                label: l10n.format(
                    byAgent ? "permission.agentIn" : "permission.onceIn", table: .session, app.name
                ),
                action: { answer(.once) }
            )
        }
        .accessibilityElement(children: .contain)
    }
}

/// A button only a hardware mouse click activates. AXPress and AppleScript
/// return false and do nothing. (The bar panel never becomes key, so the
/// control never receives key presses.)
private struct HardwareConfirmControl: NSViewRepresentable {
    @Environment(\.l10n) private var l10n
    var title: String
    var label: String
    var prominent = true
    var action: () -> Void

    func makeNSView(context: Context) -> HardwareConfirmNSView {
        let view = HardwareConfirmNSView()
        update(view)
        return view
    }

    func updateNSView(_ nsView: HardwareConfirmNSView, context: Context) {
        update(nsView)
    }

    /// As wide as its words in any language.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: HardwareConfirmNSView, context: Context) -> CGSize? {
        nsView.intrinsicContentSize
    }

    private func update(_ view: HardwareConfirmNSView) {
        view.title = title
        view.prominent = prominent
        view.setAccessibilityLabel(label)
        view.setAccessibilityHelp(l10n.string("confirm.help", table: .session))
        view.onConfirm = action
        view.needsDisplay = true
    }
}

final class HardwareConfirmNSView: NSView {
    /// Every hardware click on such a button, before its action runs (wired by
    /// AppDelegate: the session takes it as the proof).
    static var clicked: ((TapEvent) -> Void)?
    /// A program's click on such a button.
    static var refused: (() -> Void)?

    var onConfirm: (() -> Void)?
    var title = L10n.english.string("confirm", table: .common)
    var prominent = true

    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }

    /// The bar panel never becomes key, so every click on it is a "first
    /// mouse": without this AppKit swallows the click and the confirmation
    /// can never be given (it timed out instead).
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // A plain view is left out unless it says so: VoiceOver could not find
        // the button.
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityEnabled(true)
    }

    required init?(coder: NSCoder) { nil }

    private var attributedTitle: NSAttributedString {
        NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 14.5, weight: .semibold),
            .foregroundColor: prominent ? Mono.nsOnAccent : Mono.nsPrimary,
        ])
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: ceil(attributedTitle.size().width) + 2 * MonoControl.sidePadding, height: MonoControl.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = RoundedRectangle(cornerRadius: Mono.controlRadius, style: .continuous)
        (prominent ? Mono.nsAccent : Mono.nsControl).setFill()
        NSBezierPath(cgPath: shape.path(in: bounds).cgPath).fill()
        let text = attributedTitle
        let size = text.size()
        text.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
    }

    override func mouseDown(with event: NSEvent) {
        guard let click = event.cgEvent.map({ TapEvent($0, type: $0.type) }), click.isHardware else {
            Self.refused?()
            return
        }
        Self.clicked?(click)
        onConfirm?()
    }

    override func keyDown(with event: NSEvent) {
        guard let cg = event.cgEvent, TapEvent(cg, type: cg.type).isHardware else { return }
        if event.keyCode == 36 || event.keyCode == 49 || event.keyCode == 76 {
            onConfirm?()
        } else {
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        false
    }
}

// MARK: - Step tracker

/// Equal parts of one line: white when done, half white while it is the step's
/// turn, empty before. Under each its name, the current one in white.
struct StepTrackerView: View {
    var steps: [Step]

    var body: some View {
        if !steps.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    StepColumnView(step: step, index: index, total: steps.count)
                }
            }
            .accessibilityElement(children: .contain)
        }
    }
}

private struct StepColumnView: View {
    @Environment(\.l10n) private var l10n
    var step: Step
    var index: Int
    var total: Int
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ProgressLine(filled: filled)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: filled)
            HStack(spacing: 4) {
                if differentiate, step.status == .completed {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold))
                }
                Text(SessionDisplay(l10n).step(step.title))
                    .lineLimit(1)
            }
            .font(step.status == .current ? MonoType.step.weight(.semibold) : MonoType.small)
            .foregroundStyle(step.status == .current ? Mono.primary : Mono.secondary)
            .frame(height: 17, alignment: .bottom)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(step.detail.map(SessionDisplay(l10n).stage) ?? "")
        .accessibilityElement()
        .accessibilityLabel(l10n.format(
            "step.label", table: .session, Int64(index + 1), Int64(total), SessionDisplay(l10n).step(step.title), statusText
        ))
        .accessibilityValue(step.detail.map(SessionDisplay(l10n).stage) ?? "")
    }

    private var filled: Double {
        switch step.status {
        case .completed: 1
        case .current: 0.5
        case .upcoming: 0
        }
    }

    private var statusText: String {
        switch step.status {
        case .completed: l10n.string("step.completed", table: .session)
        case .current: l10n.string("step.current", table: .session)
        case .upcoming: l10n.string("step.upcoming", table: .session)
        }
    }
}

// MARK: - Local model badge

/// "Local model" badge: a popover with only true statements - the model file,
/// the backend, and the no-network guarantee.
struct LocalModelBadgeView: View {
    @Environment(\.l10n) private var l10n
    @State private var showPopover = false

    var body: some View {
        Button(action: { showPopover.toggle() }) {
            HStack(spacing: 7) {
                Image(systemName: "lock")
                    .font(.system(size: 11))
                Text(l10n.string("model.title", table: .session))
                    .font(MonoType.small)
            }
            .foregroundStyle(Mono.secondary)
            .frame(minHeight: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showPopover, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text(SkyfallCore.LITERT_MODEL_FILENAME)
                    .font(.caption.monospaced())
                Text(l10n.string("model.backend", table: .session))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(l10n.string("model.network", table: .session))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
        }
        .accessibilityLabel(l10n.string("model.title", table: .session))
        .accessibilityHint(l10n.string("model.hint", table: .session))
    }
}

// MARK: - Click ripples

/// The ripple feedback store: each performed click drops an expanding,
/// fading ring at its point on the click-through overlay. Points
/// count from the corner of the screen the overlay covers.
@MainActor
final class RippleStore: ObservableObject {
    struct Mark: Identifiable {
        let id = UUID()
        let point: CGPoint
    }

    @Published var marks: [Mark] = []
    @Published var expanded: Set<UUID> = []
    @Published var look = CursorLook()

    func addRipple(at point: CGPoint, reduceMotion: Bool = false) {
        let mark = Mark(point: point)
        marks.append(mark)
        if reduceMotion {
            // No expansion: a plain ring that fades out where it landed.
            withAnimation(.easeIn(duration: 0.4)) {
                _ = expanded.insert(mark.id)
            }
        } else {
            withAnimation(.easeOut(duration: 0.45)) {
                _ = expanded.insert(mark.id)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
            self.marks.removeAll { $0.id == mark.id }
            self.expanded.remove(mark.id)
        }
    }
}

/// The click-through ripple overlay: expanding rings where Skyfall clicked.
/// Purely visual — the panel ignores mouse events, so input passes through.
struct RippleOverlayView: View {
    @ObservedObject var store: RippleStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(store.marks) { mark in
                    let grew = store.expanded.contains(mark.id)
                    Circle()
                        .strokeBorder(store.look.tint.color, lineWidth: 2.5)
                        .frame(width: 26 * store.look.size, height: 26 * store.look.size)
                        .scaleEffect(reduceMotion ? 1 : (grew ? 2.4 : 1))
                        .opacity(grew ? 0 : 0.9)
                        .position(mark.point)
                }
            }
            .accessibilityElement(children: .ignore)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Pointer preview

/// Where the pointer is while Skyfall draws. Apart from the snapshot: it
/// changes 60 times a second and only moves the cursor.
@MainActor
final class PointerTrack: ObservableObject {
    @Published var point: CGPoint?
}

/// The cursor at the pen, not at the middle of the area.
private struct DrawingCursor: View {
    @ObservedObject var track: PointerTrack
    let origin: CGPoint
    var look: CursorLook
    let start: CGPoint
    let canvas: CGSize
    let words: CursorWords

    var body: some View {
        let pen = track.point.map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) }
        AgentCursorView(look: look, point: pen ?? start, canvas: canvas, words: words)
    }
}

/// Where an action is: only shown, being done, or done. The cursor's words
/// follow it, so "Clicking" never stands beside a click that waits for a yes.
public enum ActionPhase: Equatable {
    case proposed, performing, performed
}

/// The click-through overlay: Skyfall's cursor at the action's point, or a
/// banner for an action without one. It only draws; it never clicks.
public struct PointerPreviewView: View {
    @Environment(\.l10n) private var l10n
    public var action: ProposedAction
    public var phase: ActionPhase
    /// Snapshot mode: place the cursor at this canvas point instead of the
    /// action's screen point (the live panel uses the screen point).
    public var canvasPoint: CGPoint?
    /// The top-left corner of the screen the overlay covers, in the
    /// coordinates of the action's point.
    var origin = CGPoint.zero
    var look: CursorLook
    /// The cursor glides between targets of one request, not across requests.
    var requestID: String?
    var track: PointerTrack?

    init(
        action: ProposedAction, phase: ActionPhase = .proposed, look: CursorLook = CursorLook(),
        requestID: String? = nil, canvasPoint: CGPoint? = nil, track: PointerTrack? = nil
    ) {
        self.track = track
        self.action = action
        self.phase = phase
        self.look = look
        self.requestID = requestID
        self.canvasPoint = canvasPoint
    }

    /// What the overlay shows for a snapshot; nil keeps it off the screen.
    static func content(of snapshot: SessionSnapshot, now: Date = Date()) -> (action: ProposedAction, phase: ActionPhase)? {
        guard snapshot.isActive(now: now) else { return nil }
        if let action = snapshot.performing {
            switch snapshot.response {
            case nil: return (action, .performing)
            case .completed: return (action, .performed)
            case .cancelled, .failed: return nil
            }
        }
        return snapshot.proposedAction.map { ($0, .proposed) }
    }

    public var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.clear
                switch action.kind {
                case .answer, .decline, .ask:
                    // The card carries these; the overlay stays clear.
                    EmptyView()
                case .click, .type, .scroll, .drag, .point, .highlight:
                    if let target = action.point {
                        let point = canvasPoint ?? CGPoint(x: target.x - origin.x, y: target.y - origin.y)
                        if action.kind == .highlight { highlight(at: point) }
                        let words = CursorWords(action: action, phase: phase, l10n: l10n)
                        if action.kind == .drag, phase != .proposed, let track {
                            DrawingCursor(track: track, origin: origin, look: stuckToPen, start: point, canvas: geo.size, words: words)
                        } else {
                            AgentCursorView(look: look, point: point, canvas: geo.size, words: words)
                                .id(requestID)
                        }
                    } else {
                        banner
                    }
                case .open, .openURL, .key:
                    banner
                }
            }
            .accessibilityElement()
            .accessibilityLabel(l10n.string("pointer.label", table: .session))
            .accessibilityValue(pointerValue)
        }
    }

    /// Gliding would trail behind the line.
    private var stuckToPen: CursorLook {
        var look = look
        look.glides = false
        return look
    }

    /// No screen point: a Skyfall banner at the top of the screen instead of
    /// an ambiguous cursor in the middle.
    private var banner: some View {
        VStack {
            SkyfallNotificationBanner(action: action)
                .id(notificationIdentity)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, 28)
    }

    /// Identity for the notification banner: a new proposal re-creates the
    /// banner so its entrance animation plays once per proposal, not on
    /// every tick re-render.
    private var notificationIdentity: String {
        "\(action.kind)|\(action.label ?? "")|\(action.text ?? "")|\(action.keys ?? "")|\(action.app ?? "")"
    }

    private func highlight(at point: CGPoint) -> some View {
        let width = max(action.width ?? 80, 24)
        let height = max(action.height ?? 18, 12)
        return RoundedRectangle(cornerRadius: 3, style: .continuous)
            .strokeBorder(look.tint.color, lineWidth: 2)
            .background(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(look.tint.color.opacity(0.18))
            )
            .frame(width: width, height: height)
            .position(x: point.x + width / 2, y: point.y + height / 2)
    }

    private var pointerValue: String {
        guard phase == .proposed else { return CursorWords(action: action, phase: phase, l10n: l10n).tag }
        let display = SessionDisplay(l10n)
        let target = action.label ?? action.visionTarget ?? l10n.string("target.name", table: .session)
        switch action.kind {
        case .click: return l10n.format("pointer.click", table: .session, target)
        case .key: return l10n.format("pointer.key", table: .session, action.keys ?? "")
        case .type: return l10n.format("pointer.type", table: .session, action.text ?? "")
        case .scroll: return l10n.format("pointer.scroll", table: .session, display.direction(action.direction))
        case .drag: return l10n.string("pointer.drag", table: .session)
        case .open: return l10n.format("pointer.open", table: .session, action.app ?? "")
        case .openURL: return l10n.format("pointer.open", table: .session, action.label ?? action.text ?? "")
        case .point: return l10n.format("pointer.point", table: .session, target)
        case .highlight:
            return l10n.format(
                "pointer.highlight", table: .session, action.label ?? action.text ?? l10n.string("pointer.text", table: .session)
            )
        case .answer: return l10n.format("proposal.answer", table: .session, action.text ?? "")
        case .decline: return l10n.format("proposal.decline", table: .session, display.reason(action.text ?? ""))
        case .ask: return display.question(action.question ?? "")
        }
    }
}

/// The app icon for an `open` action: the running app's icon, falling back to
/// the installed bundle's icon when the app has not launched yet (or its icon
/// is not loaded) — so the preview shows the real icon instead of a
/// placeholder.
private func appIcon(named name: String, bundleId: String? = nil) -> NSImage? {
    if let running = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name }),
       let icon = running.icon {
        return icon
    }
    if let bundleId, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
        return NSWorkspace.shared.icon(forFile: url.path)
    }
    return nil
}

/// A notification-style banner for previews that carry no screen point
/// (open, open URL, press). It is headlined from Skyfall — waveform and app name —
/// so it never reads as part of the target app, and it slides in when a new
/// proposal arrives (the pointer view re-creates it per proposal via `.id`).
private struct SkyfallNotificationBanner: View {
    @Environment(\.l10n) private var l10n
    let action: ProposedAction
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            // Skyfall attribution: the waveform and the app name.
            WaveformView(activity: .idle)
                .frame(width: 40, height: 20)
            Text(l10n.string("appName", table: .common))
                .font(MonoType.strong)
            Rectangle()
                .fill(Mono.divider)
                .frame(width: 1, height: 18)
            actionContent
        }
        .foregroundStyle(Mono.primary)
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .frame(maxWidth: 460)
        .panelSurface(cornerRadius: Mono.groupRadius)
        .background { PanelShadow(cornerRadius: Mono.groupRadius) }
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : -14)
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.75)) {
                appeared = true
            }
        }
        .accessibilityElement()
        .accessibilityLabel(l10n.format("banner.notification", table: .session, summary))
    }

    private var summary: String {
        switch action.kind {
        case .open: return l10n.format("step.open", table: .session, action.label ?? "")
        case .openURL: return l10n.format("step.open", table: .session, action.text ?? action.label ?? "")
        case .key: return l10n.format("banner.press", table: .session, action.keys ?? "")
        case .scroll: return scrollText
        case .drag: return l10n.string("verb.draw", table: .session)
        case .type: return l10n.format("banner.type", table: .session, action.text ?? "")
        default: return action.label ?? ""
        }
    }

    private var scrollText: String {
        let base = l10n.format("banner.scroll", table: .session, SessionDisplay(l10n).direction(action.direction))
        guard let amount = action.amount, amount > 1 else { return base }
        return l10n.format("banner.repeat", table: .session, base, Int64(amount))
    }

    @ViewBuilder
    private var actionContent: some View {
        switch action.kind {
        case .open:
            HStack(spacing: 8) {
                if let icon = appIcon(named: action.app ?? "", bundleId: action.appBundleId) {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 26, height: 26)
                }
                Text(l10n.format("step.open", table: .session, action.label ?? ""))
                    .font(MonoType.body)
            }
        case .openURL:
            HStack(spacing: 8) {
                Image(systemName: "link")
                    .font(.system(size: 14))
                Text(l10n.format("step.open", table: .session, action.text ?? action.label ?? ""))
                    .font(MonoType.body)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        case .key:
            HStack(spacing: 8) {
                Text(l10n.string("verb.press", table: .session))
                    .font(MonoType.body)
                Text(action.keys ?? "")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .frame(minWidth: 44, minHeight: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Mono.control))
            }
        case .scroll:
            HStack(spacing: 8) {
                Image(systemName: action.direction == .up ? "arrow.up" : "arrow.down")
                    .font(.system(size: 14))
                Text(scrollText)
                    .font(MonoType.body)
            }
        case .type:
            HStack(spacing: 8) {
                Image(systemName: "text.bubble")
                    .font(.system(size: 14))
                Text(l10n.format("step.type", table: .session, action.text ?? ""))
                    .font(MonoType.body)
            }
        default:
            Text(action.label ?? "")
                .font(MonoType.body)
        }
    }
}

struct LabelChipView: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(Mono.primary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(Mono.surface))
            .overlay { Capsule().strokeBorder(Contrast.outline) }
            .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
    }
}

// MARK: - Materials

/// An app/snapshot override for the system Reduce Transparency setting (the
/// system key path is read-only in the SDK, so the override rides beside it).
private struct ReduceTransparencyOverrideKey: EnvironmentKey {
    static let defaultValue = false
}

/// Snapshot mode: `ImageRenderer` has no window behind the view, so system
/// materials come out grey. The harness sets this and swaps the materials for
/// an equivalent translucent fill, over a desktop-like backdrop, so the PNGs
/// look like the running app. The live app never sets it.
private struct SnapshotSurfaceKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var skyfallReduceTransparency: Bool {
        get { self[ReduceTransparencyOverrideKey.self] }
        set { self[ReduceTransparencyOverrideKey.self] = newValue }
    }

    var skyfallSnapshotSurface: Bool {
        get { self[SnapshotSurfaceKey.self] }
        set { self[SnapshotSurfaceKey.self] = newValue }
    }
}

/// System Settings › Accessibility › Display › Increase Contrast. SwiftUI
/// has no environment key for it, so the preference domain is read once per
/// process; under Increase Contrast the outlines are bright instead of faint.
private enum Contrast {
    static let enabled: Bool = {
        guard let value = CFPreferencesCopyAppValue(
            "highContrastMode" as CFString,
            "com.apple.universalaccess" as CFString
        ) as? Int else { return false }
        return value != 0
    }()

    static var outline: Color { enabled ? .white.opacity(0.55) : Mono.hairline }
}

/// The panel surface: Liquid Glass under a dark wash that lets hardly anything
/// through, so it looks the same on any wallpaper. Solid under Reduce
/// Transparency; in snapshot mode only the wash, for ImageRenderer draws no glass.
private struct PanelSurface: View {
    var cornerRadius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.skyfallReduceTransparency) private var overrideReduceTransparency
    @Environment(\.skyfallSnapshotSurface) private var snapshotSurface

    private var reduceTransparency: Bool { systemReduceTransparency || overrideReduceTransparency }

    /// How much of the wash covers the glass.
    private static let wash = 0.92

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency {
            shape.fill(Mono.surface).overlay { outline(shape) }
        } else if snapshotSurface {
            // Dark glass would take most of the light away; here nothing does.
            shape.fill(Mono.surface.opacity(0.97)).overlay { outline(shape) }
        } else {
            shape.fill(Mono.surface.opacity(Self.wash))
                .background { Color.clear.glassEffect(.regular, in: shape) }
                .overlay { outline(shape) }
                // Nothing of the glass outside the shape: the panel would cut it off.
                .clipShape(shape)
        }
    }

    private func outline(_ shape: RoundedRectangle) -> some View {
        shape.strokeBorder(Contrast.outline)
    }
}

/// What lifts a surface off the screen. Drawn only around the shape: under the
/// glass it would show through. It reaches up to `margin` past its frame, and a
/// panel that ends sooner cuts it off into a faint rectangle.
struct PanelShadow: View {
    static let margin: CGFloat = 56

    var cornerRadius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape.fill(.black.opacity(0.32)).blur(radius: 16).offset(y: 8)
            shape.fill(.black.opacity(0.20)).blur(radius: 3).offset(y: 1)
        }
        .mask {
            Rectangle()
                .padding(-Self.margin)
                .overlay { shape.blendMode(.destinationOut) }
                .compositingGroup()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    /// Glass, or a solid background under Reduce Transparency.
    func panelSurface(cornerRadius: CGFloat) -> some View {
        background { PanelSurface(cornerRadius: cornerRadius) }
    }
}
