import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import SkyfallCore
import SkyfallL10n
import SkyfallOnboarding
import SkyfallSession

// ---------------------------------------------------------------------------
// Snapshot harness — ImageRenderer renders the views (no screen recording
// needed) into bench/gui/. One PNG per state, named by state.
//
// SkyfallApp --snapshots [dir]   (default: <repo>/bench/gui)
// SkyfallApp --onboarding-snapshots [dir]
//                                 (default: <repo>/bench/gui; writes
//                                 onboarding/<step>-<appearance>.png)
// ---------------------------------------------------------------------------

@MainActor
enum Snapshots {
    // Drive the same raw events as the session, including for translated snapshots.
    private static func sessionText(_ key: String) -> String {
        L10n.english.string(key, table: .session)
    }

    static func renderAll(to dir: URL, l10n: L10n = .english) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func sample(_ key: String) -> String { l10n.string(key, table: .app) }
        func mock(_ elapsed: TimeInterval) -> SessionSnapshot {
            var snapshot = DemoSession.mockSnapshot(elapsed: elapsed)
            snapshot.request?.text = sample("sample.request")
            snapshot.target?.appName = sample("sample.finder")
            snapshot.target?.location = sample("sample.desktop")
            return snapshot
        }
        try renderMono(to: dir, l10n: l10n)
        let demo = mock(28)

        try render(barAndCard(demo), l10n: l10n, to: dir, name: "demo-light")
        try render(barAndCard(demo), l10n: l10n, to: dir, name: "demo-dark", dark: true)

        // The waveform: the voice meter at rising levels, then every state.
        try render(waveSheet(), l10n: l10n, to: dir, name: "mark-levels", dark: true, backdrop: .night)

        // Listening: the mic is live, the bar is expanded, no request yet.
        var listening = SessionSnapshot()
        listening.state = .listening
        listening.micEnabled = true
        listening.inputLevel = 0.42
        listening.target = demo.target
        try render(SkyfallBarView(snapshot: listening), l10n: l10n, to: dir, name: "listening")

        // Model decision: the local model picked an element.
        let modelAction = ProposedAction(
            kind: .click, label: sample("sample.weather"),
            point: CGPoint(x: 960, y: 540), p: 0.97,
            needsConfirmation: false, stage: .model
        )
        var modelSnapshot = mock(12)
        modelSnapshot.progress = 0.6
        modelSnapshot.steps = [
            Step(title: sessionText("step.understand"), status: .completed),
            Step(title: sessionText("step.target"), status: .current, detail: Stage.model.rawValue),
        ]
        modelSnapshot.proposedAction = modelAction
        try render(barAndCard(modelSnapshot), l10n: l10n, to: dir, name: "model-decision")

        // The pointer preview for that decision: ring + label, on the
        // click-through panel's canvas.
        try render(
            PointerPreviewView(action: modelAction, canvasPoint: CGPoint(x: 320, y: 120))
                .frame(width: 760, height: 240),
            l10n: l10n, to: dir, name: "model-decision-pointer"
        )

        // The cursor: every style over the phases of an action and at the
        // corner of the screen, then its Settings tab.
        try render(cursorSheet(l10n: l10n), l10n: l10n, to: dir, name: "cursor-styles")
        for dark in [false, true] {
            for style in CursorStyle.allCases {
                var look = CursorLook()
                look.style = style
                try renderInWindow(
                    Form { CursorSections(look: .constant(look)) }.formStyle(MonoFormStyle()).monoWindowContent(),
                    size: NSSize(width: SettingsTab.width, height: SettingsTab.cursor.height), dark: dark,
                    l10n: l10n, to: dir, name: "settings-cursor-\(style.rawValue)-\(dark ? "dark" : "light")"
                )
            }
        }

        for dark in [false, true] {
            try renderInWindow(
                Form { PointingSections(pointing: .constant(PointingSettings(answers: dark))) }.formStyle(MonoFormStyle()).monoWindowContent(),
                size: NSSize(width: SettingsTab.width, height: SettingsTab.pointing.height), dark: dark,
                l10n: l10n, to: dir, name: "settings-pointing-example-\(dark ? "dark" : "light")"
            )
        }

        for dark in [false, true] {
            for mode in ListeningSections.modes {
                try renderInWindow(
                    Form {
                        Section { Toggle(l10n.string("voiceInput", table: .common), isOn: .constant(true)) }
                        ListeningSections(
                            activation: .constant(mode), nameAlone: .constant(dark), staysAwakeSeconds: .constant(0)
                        )
                    }.formStyle(MonoFormStyle()).monoWindowContent(),
                    size: NSSize(width: SettingsTab.width, height: 520), dark: dark,
                    l10n: l10n, to: dir, name: "settings-listening-\(mode.rawValue)-\(dark ? "dark" : "light")"
                )
            }
        }

        // On for the first time, then in use.
        for dark in [false, true] {
            let agentsModel = AgentsModel(l10n: l10n, connector: AgentConnector(
                installer: nil, executable: "/Applications/Skyfall.app/Contents/MacOS/Skyfall",
                states: dark ? [.claudeCode: .added, .codex: .found, .cursor: .added]
                    : [.claudeCode: .found, .codex: .missing, .cursor: .found]
            ))
            if dark {
                agentsModel.connected = [
                    ConnectedAgent(client: "Claude Code", folder: "skyfall", requests: 9, lastRequest: Date()),
                    ConnectedAgent(client: "Claude Code", folder: "website"),
                    ConnectedAgent(client: "Zed"),
                ]
                agentsModel.activity = [
                    AgentActivity(client: "Claude Code", what: sample("sample.clickFolder"), state: .running),
                    AgentActivity(client: "Claude Code", what: sample("sample.readFinder"), state: .done),
                ]
            }
            let limits = AgentLimits(
                readsOnly: true, apps: ["com.apple.Notes": sample("sample.notes"), "com.apple.Safari": "Safari"],
                until: Date().addingTimeInterval(8 * 3600)
            )
            var agents = AgentSettings(isOn: true)
            if dark { agents.setLimits(limits, for: "Zed") }
            try renderInWindow(
                AgentLimitsSheet(name: "Claude Code", limits: .constant(limits)),
                size: NSSize(width: 440, height: 500), dark: dark,
                l10n: l10n, to: dir, name: "agent-limits-\(dark ? "dark" : "light")"
            )
            try renderInWindow(
                Form {
                    AgentsSections(
                        agents: .constant(agents), model: agentsModel
                    )
                }.formStyle(MonoFormStyle()).monoWindowContent(),
                size: NSSize(width: SettingsTab.width, height: dark ? 1010 : 830), dark: dark,
                l10n: l10n, to: dir, name: "settings-agents-example-\(dark ? "dark" : "light")"
            )
        }

        try renderInWindow(
            Form { CursorSections(look: .constant(CursorLook(tint: .orange, size: CursorLook.sizes.upperBound))) }
                .formStyle(MonoFormStyle()).monoWindowContent(),
            size: NSSize(width: SettingsTab.width, height: SettingsTab.cursor.height), dark: true,
            l10n: l10n, to: dir, name: "settings-cursor-large"
        )

        // The tabs with this Mac's own apps, voices and permissions.
        let settings = SettingsController(l10n: l10n)
        settings.models = try? OnboardingController(state: OnboardingState(), l10n: l10n)
        for tab in SettingsTab.allCases {
            for dark in [false, true] {
                try renderInWindow(
                    settings.snapshotView(tab), size: NSSize(width: SettingsTab.width, height: tab.height),
                    dark: dark, l10n: l10n, to: dir, name: "settings-\(tab.snapshotID)-\(dark ? "dark" : "light")"
                )
            }
        }

        for (name, words) in [("empty", [:]), ("filled", ["get hub": "GitHub", "duck line": "Dockline"])] {
            try renderInWindow(
                Form { SpeechCorrectionsSection(words: words) }.formStyle(MonoFormStyle()).monoWindowContent(),
                size: NSSize(width: SettingsTab.width, height: 260), dark: false,
                l10n: l10n, to: dir, name: "settings-corrections-\(name)"
            )
        }

        // The question about a new app, and the same action only shown.
        var permissionSnapshot = modelSnapshot
        permissionSnapshot.apply(.confirmDetails(ConfirmationDetails(
            action: sessionText("verb.click"), target: sample("sample.weatherQuoted"), app: "Safari")))
        permissionSnapshot.apply(.permissionRequest(
            AppPermissionRequest(bundleId: "com.apple.Safari", name: "Safari")))
        var agentSnapshot = permissionSnapshot
        agentSnapshot.apply(.requestedBy("Claude Code"))
        try renderInWindow(
            barAndCard(agentSnapshot), size: NSSize(width: 860, height: 400), dark: true, l10n: l10n, to: dir,
            name: "permission-agent"
        )
        var doubtSnapshot = modelSnapshot
        doubtSnapshot.apply(.requestedBy("Claude Code"))
        var doubtful = ConfirmationDetails(action: sessionText("verb.click"), target: sample("sample.proceed"), app: "Safari")
        doubtful.doubt = sessionText("reason.doubt")
        doubtSnapshot.apply(.confirmDetails(doubtful))
        doubtSnapshot.apply(.confirmRequest)
        try renderInWindow(
            barAndCard(doubtSnapshot), size: NSSize(width: 860, height: 400), dark: true, l10n: l10n, to: dir,
            name: "confirm-doubt"
        )
        var shownSnapshot = modelSnapshot
        shownSnapshot.apply(.shownOnly)
        shownSnapshot.apply(.responseDone(.completed))
        for dark in [false, true] {
            let suffix = dark ? "dark" : "light"
            try renderInWindow(barAndCard(permissionSnapshot), size: NSSize(width: 860, height: 380), dark: dark, l10n: l10n, to: dir, name: "permission-\(suffix)")
            try renderInWindow(barAndCard(shownSnapshot), size: NSSize(width: 860, height: 340), dark: dark, l10n: l10n, to: dir, name: "shown-only-\(suffix)")
        }

        // Vision fallback: the model missed, grounding proposed the point.
        let visionAction = ProposedAction(
            kind: .click, label: sample("sample.weatherLower"),
            point: CGPoint(x: 960, y: 540), p: nil,
            needsConfirmation: false, stage: .vision, visionTarget: sample("sample.weatherLower")
        )
        var visionSnapshot = mock(9)
        visionSnapshot.progress = 0.8
        visionSnapshot.steps = [
            Step(title: sessionText("step.understand"), status: .completed),
            Step(title: sessionText("step.target"), status: .current, detail: Stage.vision.rawValue),
        ]
        visionSnapshot.proposedAction = visionAction
        try render(barAndCard(visionSnapshot), l10n: l10n, to: dir, name: "vision-fallback")

        // The new action vocabulary: the pointer-borne kinds (keycap, type
        // bubble, scroll arrow, open icon) and the card-borne bodies (answer,
        // decline, ask).
        func pointerSnapshot(_ action: ProposedAction, name: String) throws {
            try render(
                PointerPreviewView(action: action, canvasPoint: CGPoint(x: 320, y: 120))
                    .frame(width: 760, height: 240),
                l10n: l10n, to: dir, name: name
            )
        }
        func cardSnapshot(
            _ action: ProposedAction, steps: [Step], name: String
        ) throws {
            var snapshot = mock(10)
            snapshot.progress = 0.75
            snapshot.steps = steps
            snapshot.proposedAction = action
            try render(barAndCard(snapshot), l10n: l10n, to: dir, name: name)
        }

        let pressAction = ProposedAction(
            kind: .key, label: "⌘R", p: nil, needsConfirmation: false,
            stage: .rule, keys: "⌘R"
        )
        try pointerSnapshot(pressAction, name: "press-pointer")

        let typeAction = ProposedAction(
            kind: .type, label: sample("sample.address"), point: CGPoint(x: 320, y: 120), p: nil,
            needsConfirmation: false, stage: .rule, text: sample("sample.pizza")
        )
        try pointerSnapshot(typeAction, name: "type-pointer")

        let scrollAction = ProposedAction(
            kind: .scroll, point: CGPoint(x: 320, y: 120), p: nil,
            needsConfirmation: false, stage: .rule,
            direction: .down, amount: 3
        )
        try pointerSnapshot(scrollAction, name: "scroll-pointer")

        // A plain "scroll down" carries no target element, so it has no
        // screen point and renders as the Skyfall notification banner.
        let scrollNoTargetAction = ProposedAction(
            kind: .scroll, p: nil, needsConfirmation: false, stage: .rule,
            direction: .down, amount: 1
        )
        try pointerSnapshot(scrollNoTargetAction, name: "scroll-banner")

        let openAction = ProposedAction(
            kind: .open, label: sample("sample.calculator"), p: nil,
            needsConfirmation: false, stage: .rule, app: sample("sample.calculator"),
            appBundleId: "com.apple.calculator"
        )
        try pointerSnapshot(openAction, name: "open-pointer")

        try cardSnapshot(
            ProposedAction(
                kind: .answer, p: nil, needsConfirmation: false, stage: .model,
                text: sample("sample.answer")
            ),
            steps: [
                Step(title: sessionText("step.understand"), status: .completed),
                Step(title: sessionText("step.target"), status: .completed, detail: Stage.model.rawValue),
                Step(title: sessionText("step.answer"), status: .current),
            ],
            name: "answer-card"
        )

        try cardSnapshot(
            ProposedAction(
                kind: .decline, p: nil, needsConfirmation: false, stage: .rule,
                text: sample("sample.decline")
            ),
            steps: [
                Step(title: sessionText("step.understand"), status: .completed),
                Step(title: sessionText("step.target"), status: .completed, detail: Stage.rule.rawValue),
                Step(title: sessionText("step.decline"), status: .current),
            ],
            name: "decline-card"
        )

        try cardSnapshot(
            ProposedAction(
                kind: .ask, p: nil, needsConfirmation: false, stage: .model,
                question: L10n.english.format("question.yesNo", table: .session, sample("sample.searchWeb"))
            ),
            steps: [
                Step(title: sessionText("step.understand"), status: .completed),
                Step(title: sessionText("step.target"), status: .completed, detail: Stage.model.rawValue),
                Step(title: sessionText("step.ask"), status: .current),
            ],
            name: "ask-card"
        )

        // Needs confirmation: the proposed action waits for an explicit yes.
        var confirmSnapshot = demo
        var confirmAction = demo.proposedAction!
        confirmAction.needsConfirmation = true
        confirmSnapshot.proposedAction = confirmAction
        confirmSnapshot.confirming = true
        try render(barAndCard(confirmSnapshot), l10n: l10n, to: dir, name: "needs-confirmation")

        // Error: inline in the status line, red, never a modal alert.
        var errorSnapshot = mock(6)
        errorSnapshot.steps = [
            Step(title: sessionText("step.understand"), status: .completed),
            Step(title: sessionText("step.target"), status: .current, detail: Stage.vision.rawValue),
        ]
        errorSnapshot.proposedAction = nil
        errorSnapshot.apply(.error(sessionText("status.capture")))
        try render(barAndCard(errorSnapshot), l10n: l10n, to: dir, name: "error")

        // Reduce Transparency: solid window background instead of material.
        try render(
            barAndCard(demo).environment(\.skyfallReduceTransparency, true),
            l10n: l10n, to: dir, name: "reduce-transparency"
        )

        // The 1440-wide composite: card above bar.
        try render(
            barAndCard(demo).frame(width: 1440, alignment: .center),
            l10n: l10n, to: dir, name: "composite-1440"
        )
    }

    @MainActor
    private static func cursorSheet(l10n: L10n) -> some View {
        let click = ProposedAction(
            kind: .click, label: l10n.string("sample.newFolder", table: .app), point: .zero, p: nil, needsConfirmation: false, stage: .rule)
        let scroll = ProposedAction(
            kind: .scroll, point: .zero, p: nil, needsConfirmation: false, stage: .rule, direction: .down)
        let point = ProposedAction(
            kind: .point, label: l10n.string("sample.share", table: .app), point: .zero, p: nil, needsConfirmation: false, stage: .rule)
        let cells: [(ProposedAction, ActionPhase, CGPoint)] = [
            (click, .proposed, CGPoint(x: 60, y: 50)), (click, .performing, CGPoint(x: 60, y: 50)),
            (scroll, .performing, CGPoint(x: 60, y: 50)), (point, .proposed, CGPoint(x: 60, y: 50)),
            (click, .proposed, CGPoint(x: 290, y: 125)),
        ]
        return VStack(spacing: 8) {
            ForEach(CursorStyle.allCases, id: \.self) { style in
                HStack(spacing: 8) {
                    ForEach(cells.indices, id: \.self) { index in
                        PointerPreviewView(
                            action: cells[index].0, phase: cells[index].1, look: CursorLook(style: style),
                            canvasPoint: cells[index].2
                        )
                        .frame(width: 300, height: 140)
                        .border(.separator)
                    }
                }
            }
        }
        .padding(16)
    }

    /// Every state of the design (docs/DESIGN-MONO.md) on its near-black
    /// backdrop, to lay beside it.
    @MainActor
    static func renderMono(to dir: URL, l10n: L10n) throws {
        func sample(_ key: String) -> String { l10n.string(key, table: .app) }
        func snapshot(_ state: SessionState, _ change: (inout SessionSnapshot) -> Void = { _ in }) -> SessionSnapshot {
            var snapshot = SessionSnapshot()
            snapshot.micEnabled = true
            snapshot.target = TargetInfo(appName: sample("sample.finder"), pid: 0, location: sample("sample.desktop"))
            snapshot.state = state
            change(&snapshot)
            return snapshot
        }
        func bar(_ name: String, voice: Bool = false, time: Double = 0, _ snapshot: SessionSnapshot) throws {
            var bar = SkyfallBarView(snapshot: snapshot)
            bar.hearsVoice = voice
            try render(
                bar.padding(20).environment(\.waveformTime, time), l10n: l10n, to: dir, name: "mono-\(name)", dark: true, backdrop: .night
            )
        }
        func pill(_ name: String, _ snapshot: SessionSnapshot) throws {
            let size = BarMorph.pillSize
            try render(
                BarMorph(
                    progress: 0, bar: SkyfallBarView(snapshot: snapshot), expanded: false, barSize: size,
                    pillCenter: CGPoint(x: size.width / 2, y: size.height / 2)
                ).padding(20),
                l10n: l10n, to: dir, name: "mono-\(name)", dark: true, backdrop: .night
            )
        }
        func request(_ snapshot: inout SessionSnapshot, _ text: String, _ elapsed: TimeInterval) {
            snapshot.request = RequestInfo(id: "mono", text: text, startedAt: Date().addingTimeInterval(-elapsed - 0.2))
        }

        let waiting = snapshot(.listening) { $0.awaitsPhrase = true }
        try pill("pill", waiting)
        try bar("bar-wake", waiting)
        try bar("bar-listening", snapshot(.listening) { $0.inputLevel = 0.003 })
        try bar("bar-voice", voice: true, snapshot(.listening) { $0.inputLevel = 0.16 })
        try bar("bar-understanding", time: 2.8, snapshot(.acting) {
            $0.statusText = sessionText("status.understand")
            $0.progress = 0.18
        })
        try bar("bar-acting", time: 2.8, snapshot(.acting) {
            $0.statusText = sessionText("step.createFolder")
            $0.progress = 0.66
        })
        try bar("bar-speaking", time: 0.7, snapshot(.speaking))
        try bar("bar-stopping", snapshot(.stopping) { $0.progress = 0.5 })
        try bar("bar-muted", snapshot(.micMuted) {
            // Something just finished, or the bar would be folded.
            request(&$0, "", 1)
            $0.micEnabled = false
            $0.response = .completed
            $0.responseDoneAt = Date()
        })

        // Not in the design: what may make the bar wider or higher.
        let everywhere = snapshot(.listening) {
            $0.policy = .always
            $0.awaitsPhrase = true
        }
        try pill("pill-everywhere", everywhere)
        try bar("bar-everywhere", everywhere)
        try bar("bar-paused", snapshot(.acting) {
            request(&$0, "", 3)
            $0.apply(.livePaused(LivePauseInfo(reason: "you took over", releasedInputs: 0, latencyMs: 0)))
            $0.apply(.undoOffer(UndoOffer(kind: .typing, label: "Undo typing", shortcut: "⌘Z")))
        })
        try bar("bar-error", snapshot(.listening) { $0.apply(.error(sessionText("status.capture"))) })
        try bar("bar-long-error", snapshot(.listening) { $0.apply(.error(sessionText("status.tap"))) })
        try bar("bar-long-name", snapshot(.acting) {
            $0.statusText = sessionText("status.understand")
            $0.progress = 0.4
            $0.target?.location = "Quarterly planning — Google Chrome"
        })

        func card(_ name: String, typing: Bool = false, _ snapshot: SessionSnapshot) throws {
            var card = SkyfallCardView(snapshot: snapshot)
            card.typing = typing
            let height = NSHostingView(rootView: card.skyfallLocalization(l10n)).fittingSize.height
            try renderInWindow(
                card, size: NSSize(width: SkyfallCardView.width + 40, height: height + 40), dark: true,
                l10n: l10n, to: dir, name: "mono-card-\(name)", backdrop: .night
            )
        }
        func steps(_ names: [String], current: Int) -> [Step] {
            names.enumerated().map { index, name in
                Step(title: sessionText(name), status: index < current ? .completed : index == current ? .current : .upcoming)
            }
        }
        let folder = ["step.understand", "step.findFiles", "step.createFolder"]
        let act = ["step.understand", "step.target", "step.act"]
        try card("understand", snapshot(.acting) {
            request(&$0, sample("sample.request"), 0)
            $0.steps = steps(folder, current: 0)
        })
        try card("create", snapshot(.acting) {
            request(&$0, sample("sample.request"), 2)
            $0.steps = steps(folder, current: 2)
        })
        var weather = ConfirmationDetails(
            action: sessionText("verb.click"), target: sample("sample.weather"), app: "Safari")
        try card("permission", snapshot(.acting) {
            request(&$0, "Show me the weather forecast", 2)
            $0.steps = steps(act, current: 2)
            $0.apply(.confirmDetails(weather))
            $0.apply(.permissionRequest(AppPermissionRequest(bundleId: "com.apple.Safari", name: "Safari")))
        })
        try card("question", snapshot(.listening) {
            request(&$0, "Open the new one", 0)
            $0.steps = steps(["step.understand", "step.ask"], current: 1)
            $0.proposedAction = ProposedAction(
                kind: .ask, p: nil, needsConfirmation: false, stage: .model,
                question: L10n.english.format("question.yesNo", table: .session, sample("sample.newFolder"))
            )
        })
        try card("paused", typing: true, snapshot(.acting) {
            request(&$0, sample("sample.request"), 3)
            $0.steps = steps(act, current: 2)
            $0.apply(.livePaused(LivePauseInfo(reason: "you took over", releasedInputs: 0, latencyMs: 0)))
            $0.apply(.undoOffer(UndoOffer(kind: .typing, label: "Undo typing", shortcut: "⌘Z")))
        })
        weather = ConfirmationDetails(action: sessionText("verb.click"), target: sample("sample.proceed"), app: "Safari")
        weather.doubt = sessionText("reason.doubt")
        try card("confirm", snapshot(.acting) {
            request(&$0, "Press Proceed", 0)
            $0.requestedBy = "Claude Code"
            $0.steps = steps(act, current: 2)
            $0.apply(.confirmDetails(weather))
            $0.apply(.confirmRequest)
        })
    }

    @MainActor
    private static func waveSheet() -> some View {
        func wave(_ activity: WaveformView.Activity, rms: Double = 0, wide: Bool = false, time: Double = 0) -> some View {
            WaveformView(activity: activity, rms: rms)
                .frame(width: wide ? BarMorph.wideWave : BarMorph.waveSize.width, height: BarMorph.waveSize.height)
                .environment(\.waveformTime, time)
        }
        let states: [WaveformView.Activity] = [.idle, .muted, .waiting, .stopping]
        return VStack(alignment: .leading, spacing: 16) {
            ForEach([0.0, 0.7, 1.6], id: \.self) { time in
                HStack(spacing: 24) {
                    wave(.listening, rms: 0.16, wide: true, time: time)
                    wave(.speaking, wide: true, time: time)
                    wave(.working, time: time)
                }
            }
            HStack(spacing: 24) {
                ForEach([0.002, 0.008, 0.03, 0.1], id: \.self) { wave(.listening, rms: $0) }
            }
            HStack(spacing: 24) {
                ForEach(states, id: \.self) { wave($0) }
            }
        }
        .padding(24)
    }

    /// Three deterministic beats from one request, rendered from the live
    /// SwiftUI panels with mock session data for the README animation.
    static func renderReadmeFrames(to dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var understanding = DemoSession.mockSnapshot(elapsed: 2)
        understanding.steps = [
            Step(title: sessionText("step.understand"), status: .current),
            Step(title: sessionText("step.findFiles"), status: .upcoming),
            Step(title: sessionText("step.createFolder"), status: .upcoming),
        ]
        understanding.progress = 0.18
        understanding.statusText = sessionText("status.understand")
        understanding.proposedAction = nil

        let finding = DemoSession.mockSnapshot(elapsed: 8)

        var confirm = DemoSession.mockSnapshot(elapsed: 12)
        confirm.steps = [
            Step(title: sessionText("step.understand"), status: .completed),
            Step(title: sessionText("step.findFiles"), status: .completed),
            Step(title: sessionText("step.createFolder"), status: .current),
        ]
        confirm.progress = 1
        confirm.statusText = sessionText("status.review")
        confirm.proposedAction = ProposedAction(
            kind: .click,
            label: L10n.english.string("sample.newFolder", table: .app),
            point: CGPoint(x: 960, y: 540),
            p: 0.98,
            needsConfirmation: true,
            stage: .model
        )
        confirm.confirming = true

        let beats = [understanding, finding, confirm]
        for (index, snapshot) in beats.enumerated() {
            // In a window: ImageRenderer cannot draw the Confirm button.
            try renderInWindow(
                barAndCard(snapshot)
                    .frame(width: 860, height: 400, alignment: .bottom)
                    .padding(.bottom, 28),
                size: NSSize(width: 860, height: 428), dark: true, to: dir,
                name: String(format: "frame-%02d", index + 1)
            )
        }
        try ReadmeDemo.render(to: dir)
    }

    /// Onboarding: every step in Light and Dark, each on its own scratch
    /// defaults suite so the record never touches the real one. The steps
    /// before the rendered one are marked complete (the rail shows them
    /// done). The download step also renders mid-download and at the
    /// window's minimum size, where its button must still be visible.
    @MainActor
    static func renderOnboarding(to dir: URL, l10n: L10n = .english) async throws {
        let onboarding = dir.appendingPathComponent("onboarding")
        try FileManager.default.createDirectory(at: onboarding, withIntermediateDirectories: true)
        // The download step's scan hashes whatever the model root holds;
        // point it at an empty scratch root so the snapshots show the
        // fresh-user state without hashing the real multi-GB model.
        let scratchModels = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("skyfall.snapshot-models")
        try FileManager.default.createDirectory(
            at: scratchModels, withIntermediateDirectories: true)
        setenv("SKYFALL_MODEL_PATH", scratchModels.path, 1)
        let regular = NSSize(width: 720, height: 600)
        let minimum = NSSize(width: 640, height: 500)
        for dark in [false, true] {
            for step in OnboardingStep.allCases {
                let stepName: String
                switch step {
                case .welcome: stepName = "welcome"
                case .download: stepName = "download"
                case .prepare: stepName = "prepare"
                case .permissions: stepName = "permissions"
                case .tryIt: stepName = "try-it"
                case .done: stepName = "done"
                }
                try await renderOnboardingStep(step, name: stepName, size: regular, dark: dark, l10n: l10n, to: onboarding)
            }
            try await renderOnboardingStep(
                .download, name: "download-minimum", size: minimum, dark: dark, parakeet: true, l10n: l10n, to: onboarding)
            try await renderOnboardingStep(
                .permissions, name: "permissions-needed", size: minimum, dark: dark, granted: false, l10n: l10n, to: onboarding)
            try await renderOnboardingStep(
                .download, name: "download-running", size: regular, dark: dark, downloading: true, l10n: l10n, to: onboarding)
        }
    }

    @MainActor
    private static func renderOnboardingStep(
        _ step: OnboardingStep, name: String, size: NSSize, dark: Bool,
        downloading: Bool = false, parakeet: Bool = false, granted: Bool = true, l10n: L10n, to dir: URL
    ) async throws {
        // A path, not a name: a named suite leaves a file in ~/Library/Preferences
        // even after its domain is removed.
        let suite = NSTemporaryDirectory() + "skyfall.onboarding.snapshot.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let state = OnboardingState(defaults: defaults)
        for prior in OnboardingStep.allCases where prior.rawValue < step.rawValue {
            state.markComplete(prior)
        }
        let controller = try OnboardingController(state: state, l10n: l10n)
        if parakeet {
            state.setAcceptedTerms(true)
            // Not setVoiceEngine: that also writes the app's real setting.
            state.includeVoice = true
            state.voiceEngine = .parakeet
        }
        var seed: [String: DownloadProgress] = [:]
        if downloading, let model = controller.lock.model.first {
            state.setAcceptedTerms(true)
            state.setDownloadStatus(.running(progress: nil), for: model.id)
            seed[model.id] = DownloadProgress(
                artifactID: model.id, received: model.bytes * 43 / 100, total: model.bytes,
                bytesPerSecond: 24_000_000, timeRemaining: nil
            )
        }
        let view = OnboardingRootView(
            state: state, controller: controller, startingStep: step,
            initialPermissions: PermissionSnapshot(
                accessibility: granted, screenRecording: granted, microphone: false),
            seedProgress: seed, l10n: l10n
        )
        // An offscreen window, not ImageRenderer: that one leaves scroll
        // views blank, which hid the download step from these snapshots.
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        let host = NSHostingView(rootView: view.skyfallLocalization(l10n).environment(\.controlActiveState, .key))
        window.contentView = host
        window.setContentSize(size)
        host.layoutSubtreeIfNeeded()
        // Let onAppear's installed-model scan settle.
        try await Task.sleep(nanoseconds: 300_000_000)
        host.layoutSubtreeIfNeeded()
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { throw SnapshotsError.renderFailed(name) }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        window.close()
        let file = "\(name)-\(dark ? "dark" : "light")"
        guard let image = rep.cgImage,
              let composited = windowBackgroundComposited(under: image, dark: dark),
              let data = NSBitmapImageRep(cgImage: composited).representation(using: .png, properties: [:])
        else { throw SnapshotsError.renderFailed(file) }
        let url = dir.appendingPathComponent("\(file).png")
        try data.write(to: url)
        print(l10n.format("snapshot.wroteSize", table: .app, url.path, String(composited.width), String(composited.height)))
    }

    /// For views holding AppKit controls, which ImageRenderer leaves blank.
    @MainActor
    static func renderInWindow(
        _ view: some View, size: NSSize, dark: Bool, l10n: L10n = .english, to dir: URL, name: String,
        backdrop: SnapshotBackdrop = .desktop
    ) throws {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: snapshotContent(
            view.skyfallLocalization(l10n).frame(width: size.width, height: size.height), dark: dark))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // Two pixels a point, also when the main display has fewer.
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { throw SnapshotsError.renderFailed(name) }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        window.close()
        guard let image = rep.cgImage, let composited = composited(image, over: backdrop, dark: dark),
              let data = NSBitmapImageRep(cgImage: composited).representation(using: .png, properties: [:])
        else { throw SnapshotsError.renderFailed(name) }
        try data.write(to: dir.appendingPathComponent("\(name).png"))
        print(l10n.format("snapshot.wrote", table: .app, name))
    }

    /// Card above bar, the live stacking (the card anchors above the bar).
    private static func barAndCard(_ snapshot: SessionSnapshot) -> some View {
        VStack(spacing: 18) {
            SkyfallCardView(snapshot: snapshot)
            SkyfallBarView(snapshot: snapshot)
        }
    }

    /// What the rendered view composites over: ImageRenderer has no window
    /// and no desktop, so the snapshot would otherwise float on transparency.
    enum SnapshotBackdrop {
        /// The desktop-like gradient the overlay panels float over.
        case desktop
        /// The standard window background the onboarding window's content
        /// sits on — the real onboarding window is a standard titled window,
        /// not a panel over the desktop.
        case window
        /// The design image's: near-black, a little light from the top left.
        case night
    }

    private static func composited(_ image: CGImage, over backdrop: SnapshotBackdrop, dark: Bool) -> CGImage? {
        switch backdrop {
        case .desktop: backdropComposited(under: image, colors: [[0.66, 0.70, 0.77, 1], [0.81, 0.83, 0.86, 1], [0.47, 0.56, 0.40, 1]])
        case .window: windowBackgroundComposited(under: image, dark: dark)
        case .night: backdropComposited(under: image, colors: [[0.09, 0.09, 0.09, 1], [0.03, 0.03, 0.03, 1], [0, 0, 0, 1]])
        }
    }

    /// The content the renderer sees: the snapshot-surface flag plus the
    /// appearance the Light/Dark snapshots render in.
    @MainActor
    private static func snapshotContent(
        _ view: some View, dark: Bool
    ) -> AnyView {
        AnyView(
            view
                .environment(\.skyfallSnapshotSurface, true)
                .environment(\.colorScheme, dark ? .dark : .light)
        )
    }

    @MainActor
    private static func render(
        _ view: some View, l10n: L10n, to dir: URL, name: String,
        dark: Bool = false, scale: CGFloat = 2,
        backdrop: SnapshotBackdrop = .desktop
    ) throws {
        // Semantic colors resolve against the process appearance and
        // ImageRenderer has no window, so pin the appearance around the
        // render (the environment alone does not reach NSColor bridging).
        let previousAppearance = NSApplication.shared.appearance
        NSApplication.shared.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        defer { NSApplication.shared.appearance = previousAppearance }
        let renderer = ImageRenderer(content: snapshotContent(view.skyfallLocalization(l10n), dark: dark))
        renderer.scale = scale
        renderer.isOpaque = false
        guard let cgImage = renderer.cgImage else {
            throw SnapshotsError.renderFailed(name)
        }
        let composited = composited(cgImage, over: backdrop, dark: dark) ?? cgImage
        let rep = NSBitmapImageRep(cgImage: composited)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw SnapshotsError.renderFailed(name)
        }
        let url = dir.appendingPathComponent("\(name).png")
        try data.write(to: url)
        print(l10n.format("snapshot.wroteSize", table: .app, url.path, String(composited.width), String(composited.height)))
    }

    /// A soft gradient (for the desktop: grey-blue sky above, hill green below)
    /// composited under the rendered view, so the translucent snapshot fills
    /// read as frosted glass over a desktop, like the running app.
    private static func backdropComposited(under image: CGImage, colors: [[CGFloat]]) -> CGImage? {
        let width = image.width, height = image.height
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let stops = colors.map { CGColor(colorSpace: space, components: $0)! } as CFArray
        guard let gradient = CGGradient(colorsSpace: space, colors: stops, locations: [0, 0.55, 1]) else { return nil }
        // CG origin is bottom-left.
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: 0, y: CGFloat(height)), end: CGPoint(x: 0, y: 0),
            options: []
        )
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// The standard window background, resolved per appearance: the
    /// onboarding window's content view is transparent, so its content reads
    /// over `NSColor.windowBackgroundColor` — the snapshot fills the same
    /// color first and looks like the real standard window.
    private static func windowBackgroundComposited(under image: CGImage, dark: Bool) -> CGImage? {
        let width = image.width, height = image.height
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
        // Resolve inside the drawing appearance: .cgColor outside it drops
        // back to the catalog default (white) in every appearance.
        var cgColor: CGColor = NSColor.windowBackgroundColor.cgColor
        appearance.performAsCurrentDrawingAppearance {
            cgColor = NSColor.windowBackgroundColor.cgColor
        }
        context.setFillColor(cgColor)
        context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        return context.makeImage()
    }
}

enum SnapshotsError: Error {
    case renderFailed(String)
}
