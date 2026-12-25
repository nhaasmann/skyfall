import AppKit
import SkyfallL10n
import SkyfallSession
import SwiftUI
import Testing
@testable import SkyfallApp

/// The bar folding to the pill and back.
@MainActor @Suite struct BarFoldTests {
    private let undo = UndoOffer(kind: .typing, label: "Undo typing", shortcut: "⌘Z", appName: "Notes")

    private func bar(listening: Bool) -> SkyfallBarView {
        var snapshot = SessionSnapshot()
        snapshot.state = listening ? .listening : .micMuted
        return SkyfallBarView(snapshot: snapshot)
    }

    private func update(_ panels: PanelController, listening: Bool) {
        panels.update(
            bar: bar(listening: listening), card: SkyfallCardView(snapshot: SessionSnapshot()),
            pointer: nil, targetPid: 0, hasPointer: false
        )
    }

    @Test func theSurfaceGrowsFromThePillToTheWholeBar() {
        func morph(_ progress: Double, widening: Double = 0) -> BarMorph {
            BarMorph(
                progress: progress, widening: widening, bar: bar(listening: true), expanded: true,
                barSize: CGSize(width: 600, height: 66), pillCenter: CGPoint(x: 300, y: 42)
            )
        }
        #expect(morph(0).surface == CGRect(x: 258.5, y: 18, width: 83, height: 48))
        #expect(morph(0).waveCenter == CGPoint(x: 300, y: 42))
        #expect(morph(0).waveWidth == 58)
        #expect(morph(1).surface == CGRect(x: 0, y: 0, width: 600, height: 66))
        #expect(morph(1).waveCenter == CGPoint(x: 66, y: 33))
        #expect(morph(1).waveWidth == 92)
        // Someone speaks: it grows to the right, the bar does not.
        #expect(morph(1, widening: 1).waveCenter == CGPoint(x: 122.5, y: 33))
        #expect(morph(1, widening: 1).waveWidth == 205)
        #expect(morph(1, widening: 1).surface == morph(1).surface)
        // Folded it is always as wide as the pill's.
        #expect(morph(0, widening: 1).waveWidth == 58)
    }

    @Test func thePanelShrinksOnlyAfterTheBarHasFolded() async throws {
        _ = NSApplication.shared
        let panels = PanelController()
        update(panels, listening: true)
        let unfolded = panels.barPanel.frame
        #expect(unfolded.width > 300)
        update(panels, listening: false)
        #expect(panels.barPanel.frame == unfolded)
        // Other tests can hold the main thread, so wait for it, not for a time.
        let deadline = ContinuousClock.now + .seconds(10)
        while panels.barPanel.frame == unfolded, .now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(panels.barPanel.frame.size == NSSize(width: 83, height: 48))
    }

    @Test func unfoldingAgainWhileFoldingKeepsTheBar() async throws {
        _ = NSApplication.shared
        let panels = PanelController()
        update(panels, listening: true)
        let unfolded = panels.barPanel.frame
        update(panels, listening: false)
        update(panels, listening: true)
        try await Task.sleep(for: PanelController.foldTime + .milliseconds(300))
        #expect(panels.barPanel.frame == unfolded)
    }

    @Test func whatComesWhileTheBarFoldsShowsOnThePill() async throws {
        _ = NSApplication.shared
        let panels = PanelController()
        update(panels, listening: true)
        update(panels, listening: false)
        // "Acts in every app" has its red dot on the pill, too.
        var latest = bar(listening: false)
        latest.idle = .icon
        latest.snapshot.policy = .always
        #expect(!latest.isExpanded)
        panels.update(
            bar: latest, card: SkyfallCardView(snapshot: SessionSnapshot()),
            pointer: nil, targetPid: 0, hasPointer: false
        )
        // It folds with the look it had.
        #expect(!panels.bar.snapshot.policy.actsEverywhere)
        let deadline = ContinuousClock.now + .seconds(10)
        while !panels.bar.snapshot.policy.actsEverywhere, .now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(panels.bar.snapshot.policy.actsEverywhere)
        #expect(panels.barPanel.frame.size == BarMorph.pillSize)
    }

    @Test func theBarFoldsWhileNothingGoesOn() {
        var snapshot = SessionSnapshot()
        snapshot.apply(.awaitsPhrase(true))
        snapshot.apply(.state(.listening))
        snapshot.apply(.actingPolicy(.always))
        func isExpanded(_ idle: IdleBar) -> Bool {
            var bar = SkyfallBarView(snapshot: snapshot)
            bar.idle = idle
            bar.wakes = true
            return bar.isExpanded
        }
        #expect(isExpanded(.open))
        #expect(!isExpanded(.icon))
        #expect(!isExpanded(.hidden))
        // "Hey Skyfall", and then a pause.
        snapshot.apply(.awaitsPhrase(false))
        #expect(isExpanded(.icon))
        snapshot.apply(.awaitsPhrase(true))
        snapshot.apply(.requestStarted(id: "1", text: "Open Mail"))
        #expect(isExpanded(.hidden))
        snapshot.apply(.responseDone(.completed))
        snapshot.responseDoneAt = Date(timeIntervalSinceNow: -60)
        #expect(!isExpanded(.hidden))
    }

    @Test func aHiddenBarGoesAfterItHasFolded() async throws {
        _ = NSApplication.shared
        let panels = PanelController()
        update(panels, listening: true)
        panels.showBar()
        update(panels, listening: false)
        panels.hideBar()
        #expect(panels.barPanel.isVisible)
        let deadline = ContinuousClock.now + .seconds(10)
        while panels.barPanel.isVisible, .now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(!panels.barPanel.isVisible)
        // Needed again while it folds: it stays.
        update(panels, listening: true)
        panels.showBar()
        update(panels, listening: false)
        panels.hideBar()
        update(panels, listening: true)
        panels.showBar()
        try await Task.sleep(for: PanelController.foldTime + .milliseconds(300))
        #expect(panels.barPanel.isVisible)
        panels.hideBar()
        #expect(!panels.barPanel.isVisible)
    }

    @Test func aPillAskedForWhileTheBarFoldsStays() async throws {
        _ = NSApplication.shared
        let panels = PanelController()
        update(panels, listening: true)
        panels.showBar()
        update(panels, listening: false)
        panels.hideBar()
        panels.showBar(toFront: false)
        try await Task.sleep(for: PanelController.foldTime + .milliseconds(300))
        #expect(panels.barPanel.isVisible)
        panels.hideBar()
    }

    @Test func theFoldedPillTellsWhetherTheMicrophoneIsOn() {
        func label(muted: Bool, awaitsPhrase: Bool) -> String {
            BarWaveView(
                actsEverywhere: false, level: 0, muted: muted, folded: true, awaitsPhrase: awaitsPhrase
            ).accessibilityLabel
        }
        #expect(label(muted: true, awaitsPhrase: true) == "Skyfall, microphone muted")
        #expect(label(muted: false, awaitsPhrase: true) == "Skyfall, waiting for “Hey Skyfall”")
        #expect(label(muted: false, awaitsPhrase: false) == "Skyfall, microphone on")
    }

    @Test func theBarIsAsWideAsInTheDesignAndDoesNotGrowWithTheVoice() {
        func size(_ change: (inout SkyfallBarView) -> Void = { _ in }) -> CGSize {
            var bar = bar(listening: true)
            change(&bar)
            return NSHostingView(rootView: bar).fittingSize
        }
        #expect(size() == CGSize(width: 600, height: 66))
        #expect(size { $0.hearsVoice = true } == size())
        #expect(size { $0.typing = true } == size())
        let long = String(repeating: "A very long window title ", count: 9)
        #expect(size { $0.snapshot.target = TargetInfo(appName: "Safari", pid: 1, location: long) } == size())
        #expect(size {
            $0.typing = true
            $0.snapshot.target = TargetInfo(appName: "Safari", pid: 1, location: long)
        } == size())
        // Live, too: the panel stays as it is.
        let panels = PanelController()
        update(panels, listening: true)
        let frame = panels.barPanel.frame
        var speaking = bar(listening: true)
        speaking.hearsVoice = true
        speaking.snapshot.target = TargetInfo(appName: "Safari", pid: 0, location: long)
        panels.update(
            bar: speaking, card: SkyfallCardView(snapshot: SessionSnapshot()),
            pointer: nil, targetPid: 0, hasPointer: false
        )
        #expect(panels.barPanel.frame == frame)
    }

    @Test(arguments: UILanguage.available.map(L10n.init))
    func theMicrophoneStaysOnTheBarWhateverIsOnIt(_ l10n: L10n) {
        var full = bar(listening: true)
        full.hearsVoice = true
        full.snapshot.micEnabled = true
        full.snapshot.target = TargetInfo(appName: "Safari", pid: 1, location: String(repeating: "Long title ", count: 20))
        func fits(_ bar: SkyfallBarView) -> Bool {
            var measured = bar
            measured.staysNarrow = true
            func width(_ bar: SkyfallBarView) -> CGFloat {
                NSHostingView(rootView: bar.environment(\.l10n, l10n)).fittingSize.width
            }
            // The panel is as wide as the measured bar.
            return width(bar) <= width(measured)
        }
        #expect(full.isWaveWide)
        #expect(fits(full))
        full.snapshot.undoOffer = undo
        #expect(fits(full))
        full.speaksReply = true
        #expect(fits(full))
    }

    @Test func theBarShowsThatSkyfallTalks() {
        var bar = bar(listening: true)
        bar.speaksReply = true
        #expect(bar.shownState == .speaking)
        #expect(bar.isWaveWide)
        bar.snapshot.state = .micMuted
        #expect(bar.shownState == .speaking)
        // What is being done matters more.
        bar.snapshot.state = .acting
        #expect(bar.shownState == .acting)
        bar.snapshot.state = .stopping
        #expect(bar.shownState == .stopping)
        bar.speaksReply = false
        bar.snapshot.state = .listening
        #expect(bar.shownState == .listening)
    }

    @Test func theFoldedLineStandsStillUntilSomethingGoesOn() {
        func activity(_ state: SessionState = .listening, muted: Bool = false, folded: Bool = true, awaits: Bool = false)
            -> WaveformView.Activity {
            BarWaveView(
                actsEverywhere: false, level: 0, muted: muted, state: state, folded: folded, awaitsPhrase: awaits
            ).activity
        }
        #expect(activity() == .idle)
        #expect(activity(awaits: true) == .idle)
        #expect(activity(muted: true) == .muted)
        #expect(activity(.speaking) == .speaking)
        #expect(activity(folded: false) == .listening)
        #expect(activity(folded: false, awaits: true) == .waiting)
    }

    @Test func theWaveformWidensOnlyBesideAShortWord() {
        func isWide(_ change: (inout SkyfallBarView) -> Void) -> Bool {
            var bar = bar(listening: true)
            bar.hearsVoice = true
            change(&bar)
            return bar.isWaveWide
        }
        #expect(isWide { _ in })
        #expect(isWide { $0.hearsVoice = false; $0.snapshot.state = .speaking })
        #expect(!isWide { $0.hearsVoice = false })
        // The field lies beside the narrow one.
        #expect(!isWide { $0.typing = true })
        #expect(!isWide { $0.typing = true; $0.snapshot.state = .speaking })
        #expect(!isWide { $0.snapshot.awaitsPhrase = true })
        #expect(!isWide { $0.snapshot.state = .acting })
        // Buttons need the room.
        #expect(!isWide { $0.snapshot.undoOffer = undo })
        #expect(!isWide { $0.snapshot.paused = true })
        #expect(!isWide { $0.snapshot.statusText = "Hold ⌥Space to talk" })
    }

    @Test func aVoiceTakesAMomentToCountAndOutlastsItsPauses() {
        var voice = VoicePresence()
        let start = Date()
        func hear(_ level: Double, _ seconds: Double) -> Bool {
            voice.hear(level, at: start.addingTimeInterval(seconds))
            return voice.isPresent
        }
        // One loud moment, such as a door.
        #expect(!hear(0.9, 0))
        #expect(!hear(0.1, 0.05))
        #expect(!hear(0.9, 1))
        #expect(hear(0.9, 1.2))
        // Between syllables and words.
        #expect(hear(0, 1.3))
        #expect(hear(0, 2.2))
        #expect(hear(0.3, 2.3))
        #expect(hear(0, 2.4))
        #expect(hear(0, 3.3))
        #expect(!hear(0, 3.6))
        // Louder than a pause, but not clearly a voice.
        #expect(!hear(0.3, 3.7))
        #expect(!hear(0.3, 5))
    }

    @Test func theChoiceForTheIdleBarIsKept() {
        let defaults = UserDefaults(suiteName: NSTemporaryDirectory() + "skyfall.idle.\(UUID().uuidString)")!
        #expect(IdleBar.saved(in: defaults) == .icon)
        IdleBar.hidden.save(in: defaults)
        #expect(IdleBar.saved(in: defaults) == .hidden)
    }

    /// Set SKYFALL_FOLD_FRAMES to a folder to look at the steps in between.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKYFALL_FOLD_FRAMES"] != nil))
    func renderFrames() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SKYFALL_FOLD_FRAMES"]!)
        let view = bar(listening: true)
        let size = NSHostingView(rootView: view).fittingSize
        let pillCenter = CGPoint(x: size.width / 2, y: size.height - 24)
        let frames = VStack(spacing: 40) {
            ForEach([1, 0.8, 0.6, 0.4, 0.2, 0.05, 0], id: \.self) { progress in
                BarMorph(
                    progress: progress, bar: view, expanded: progress > 0, barSize: size,
                    pillCenter: pillCenter
                )
                .background {
                    FoldingBarShadow.Morph(progress: progress, barSize: size, pillCenter: pillCenter)
                        .padding(-PanelShadow.margin)
                }
            }
        }
        .padding(50).background(Color(white: 0.92)).environment(\.skyfallSnapshotSurface, true)
        let renderer = ImageRenderer(content: frames)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
            .write(to: folder.appendingPathComponent("fold.png"))
    }
}
