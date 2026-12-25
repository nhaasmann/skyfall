import AppKit
import AVFoundation
import SkyfallCore
import SkyfallL10n
import SkyfallOnboarding
import SkyfallSession
import SkyfallTheme
import SkyfallVoice
import SwiftUI
import UniformTypeIdentifiers

// ---------------------------------------------------------------------------
// Sections of the Settings window that look after their own values. Where
// macOS holds the truth (login item, permissions, microphones) they read it
// again whenever it may have changed.
// ---------------------------------------------------------------------------

// MARK: - General

struct StartAtLoginSection: View {
    @Environment(\.l10n) private var l10n
    /// Setup shows the same choice.
    let state: OnboardingState
    @State private var status = LoginItem.status
    @State private var problem: String?

    var body: some View {
        Section(l10n.string("startup.title", table: .settings)) {
            Toggle(isOn: Binding(get: { status == .on }, set: change)) {
                Text(l10n.string("startup.login", table: .settings))
                if status == .needsApproval {
                    Text(l10n.string("startup.disabled", table: .settings))
                }
            }
            if status == .needsApproval {
                Button(l10n.string("startup.open", table: .settings)) { LoginItem.openSystemSettings() }
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(MonoMetrics.detailFont)
                    .foregroundStyle(Mono.warning)
            }
        }
        .onAppear { status = LoginItem.status }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = LoginItem.status
        }
    }

    private func change(_ on: Bool) {
        problem = nil
        do {
            try LoginItem.set(on)
        } catch {
            problem = l10n.format("startup.error", table: .settings, error.localizedDescription)
        }
        status = LoginItem.status
        state.setStartAtLogin(status == .on)
        if on, status == .needsApproval { LoginItem.openSystemSettings() }
    }
}

struct PermissionsSection: View {
    @Environment(\.l10n) private var l10n
    let permissions: Permissions
    /// False once the window is closed, which SwiftUI does not notice.
    let isOnScreen: () -> Bool
    let onMicrophoneAllowed: () -> Void
    @State private var granted: PermissionSnapshot
    @State private var askedForScreen = false

    init(
        permissions: Permissions, isOnScreen: @escaping () -> Bool, onMicrophoneAllowed: @escaping () -> Void
    ) {
        self.permissions = permissions
        self.isOnScreen = isOnScreen
        self.onMicrophoneAllowed = onMicrophoneAllowed
        _granted = State(initialValue: permissions.snapshot())
    }

    var body: some View {
        Section(l10n.string("permissions.title", table: .settings)) {
            row(
                l10n.string("permissions.accessibility", table: .settings),
                l10n.string("permissions.accessibility.detail", table: .settings), granted.accessibility
            ) {
                Task { await permissions.requestAccessibility() }
            }
            row(l10n.string("permissions.screen", table: .settings), screenDetail, granted.screenRecording) {
                if askedForScreen {
                    permissions.openScreenRecordingSettings()
                } else {
                    // Puts Skyfall in the list, and may show the dialog of macOS.
                    askedForScreen = true
                    permissions.requestScreenRecording()
                }
            }
            if askedForScreen, !granted.screenRecording {
                LabeledContent(l10n.string("permissions.granted", table: .settings)) {
                    Button(l10n.string("permissions.relaunch", table: .settings)) { permissions.relaunch() }
                }
            }
            row(
                l10n.string("permissions.mic", table: .settings),
                l10n.string("permissions.mic.detail", table: .settings), granted.microphone
            ) {
                Task {
                    if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                        if await permissions.requestMicrophone() { onMicrophoneAllowed() }
                    } else {
                        permissions.openMicrophoneSettings()
                    }
                }
            }
        }
        .task {
            // macOS sends no message when a permission changes.
            while !Task.isCancelled {
                if isOnScreen() { granted = permissions.snapshot() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var screenDetail: String {
        askedForScreen && !granted.screenRecording
            ? l10n.string("permissions.screen.restart", table: .settings) : l10n.string("permissions.screen.detail", table: .settings)
    }

    private func row(
        _ title: String, _ detail: String, _ isGranted: Bool, allow: @escaping () -> Void
    ) -> some View {
        LabeledContent {
            if isGranted {
                Label(l10n.string("permissions.allowed", table: .settings), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Mono.primary)
            } else {
                Button(l10n.string("permissions.allow", table: .settings), action: allow)
                    .accessibilityLabel(l10n.format("permissions.allow.label", table: .settings, title))
            }
        } label: {
            Text(title)
            Text(detail)
        }
    }
}

// MARK: - Actions

struct BlockedAppsSection: View {
    @Environment(\.l10n) private var l10n
    let apps: [String: String]
    let block: (_ bundleId: String, _ name: String) -> Void
    let unblock: (_ bundleId: String) -> Void

    var body: some View {
        Section {
            ForEach(apps.sorted { $0.value < $1.value }, id: \.key) { bundleId, name in
                LabeledContent(name) {
                    Button(l10n.string("remove", table: .settings)) { unblock(bundleId) }
                        .controlSize(.small)
                        .accessibilityLabel(l10n.format("actions.stopBlocking", table: .settings, name))
                }
            }
            AddAppMenu(chosen: apps, prompt: l10n.string("actions.block", table: .settings), add: block)
        } header: {
            Text(l10n.string("actions.blocked", table: .settings))
        } footer: {
            SettingsFootnote(l10n.string("actions.blocked.detail", table: .settings))
        }
    }
}

/// Picks an app that runs, or any from the disk.
struct AddAppMenu: View {
    @Environment(\.l10n) private var l10n
    /// Not offered again, by bundle id.
    let chosen: [String: String]
    /// The button of the open panel.
    let prompt: String
    let add: (_ bundleId: String, _ name: String) -> Void

    var body: some View {
        Menu(l10n.string("actions.add", table: .settings)) {
            ForEach(running, id: \.bundleId) { app in
                Button(app.name) { add(app.bundleId, app.name) }
            }
            Divider()
            Button(l10n.string("actions.choose", table: .settings)) { choose() }
        }
        .fixedSize()
    }

    private var running: [(bundleId: String, name: String)] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0 != .current }
            .compactMap { app in
                guard let id = app.bundleIdentifier, chosen[id] == nil, let name = app.localizedName else { return nil }
                return (id, name)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = prompt
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let id = Bundle(url: url)?.bundleIdentifier else { continue }
            add(id, FileManager.default.displayName(atPath: url.path).replacing(/\.app$/, with: ""))
        }
    }
}

// MARK: - Voice

struct IgnoreMacSoundRow: View {
    @Environment(\.l10n) private var l10n
    @ObservedObject var store: SnapshotStore
    let speakReplies: Bool
    @Binding var isOn: Bool

    var body: some View {
        // Shown as on while spoken replies turn it on; the choice is kept.
        Toggle(isOn: speakReplies ? .constant(true) : $isOn) {
            Text(l10n.string("voice.ignoreMac", table: .settings))
            Text(caption)
        }
        .disabled(speakReplies)
    }

    private var caption: String {
        if speakReplies || isOn, store.snapshot.micEnabled, store.snapshot.echoCancellationMissing {
            return l10n.string("voice.ignoreMac.missing", table: .settings)
        }
        return l10n.string(speakReplies ? "voice.ignoreMac.replies" : "voice.ignoreMac.detail", table: .settings)
    }
}

struct MicrophoneRows: View {
    @Environment(\.l10n) private var l10n
    @ObservedObject var store: SnapshotStore
    let onChange: () -> Void
    @State private var chosen = VoiceSettings().inputDevice
    @State private var inputs = AudioInputs.available()

    var body: some View {
        MonoMenuPicker(
            l10n.string("permissions.mic", table: .settings),
            detail: isMissing ? l10n.string("voice.disconnected.detail", table: .settings) : nil,
            selection: Binding(get: { chosen }, set: change),
            groups: [
                [MonoMenuOption(l10n.string("voice.default", table: .settings), String?.none)],
                inputs.map { MonoMenuOption($0.name, Optional($0.id)) } + missing,
            ]
        )
        .task {
            while !Task.isCancelled {
                inputs = AudioInputs.available()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        LabeledContent(l10n.string("voice.level", table: .settings)) {
            if store.snapshot.micEnabled {
                ProgressView(value: MicLevel.display(rms: store.snapshot.inputLevel))
                    .frame(width: 180)
                    .accessibilityLabel(l10n.string("voice.level", table: .settings))
            } else {
                Text(l10n.string("voice.off", table: .settings)).foregroundStyle(Mono.secondary)
            }
        }
    }

    private var missing: [MonoMenuOption<String?>] {
        isMissing ? [MonoMenuOption(l10n.string("voice.disconnected", table: .settings), chosen)] : []
    }

    private var isMissing: Bool {
        chosen.map { id in !inputs.contains { $0.id == id } } ?? false
    }

    private func change(_ id: String?) {
        guard id != chosen else { return }
        chosen = id
        VoiceSettings().inputDevice = id
        onChange()
    }
}

struct SpeechLanguageRow: View {
    @Environment(\.l10n) private var l10n
    let engine: VoiceEngineKind
    let onChange: () -> Void
    @State private var chosen = VoiceSettings().speechLanguage
    @State private var languages: [String] = []

    var body: some View {
        MonoMenuPicker(
            l10n.string("voice.language", table: .settings),
            detail: engine == .appleSpeechAnalyzer
                ? l10n.string("voice.language.detail", table: .settings)
                : l10n.string("voice.language.apple", table: .settings),
            selection: Binding(get: { chosen }, set: change),
            options: choices.map { MonoMenuOption(Self.name($0, l10n: l10n), $0) }
        )
        .disabled(engine != .appleSpeechAnalyzer)
        .task { languages = await AppleSpeechEngine.supportedLanguages() }
    }

    /// The chosen one is there before the list has loaded.
    private var choices: [String] {
        Set(languages + [chosen]).sorted {
            Self.name($0, l10n: l10n).localizedStandardCompare(Self.name($1, l10n: l10n)) == .orderedAscending
        }
    }

    static func name(_ language: String, l10n: L10n = .english) -> String {
        l10n.locale.localizedString(forIdentifier: language) ?? language
    }

    private func change(_ language: String) {
        guard language != chosen else { return }
        chosen = language
        VoiceSettings().speechLanguage = language
        onChange()
    }
}

/// One row of the speech corrections, also while it is half filled in.
struct SpeechCorrection: Identifiable, Equatable {
    let id = UUID()
    var heard = ""
    var meant = ""

    static func rows(_ words: [String: String]) -> [SpeechCorrection] {
        words.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
            .map { SpeechCorrection(heard: $0.key, meant: $0.value) }
    }

    /// Only complete rows; of two for the same words the later one counts.
    static func words(_ rows: [SpeechCorrection]) -> [String: String] {
        var words: [String: String] = [:]
        for row in rows {
            let heard = row.heard.trimmingCharacters(in: .whitespacesAndNewlines)
            let meant = row.meant.trimmingCharacters(in: .whitespacesAndNewlines)
            if !heard.isEmpty, !meant.isEmpty { words[heard] = meant }
        }
        return words
    }
}

struct SpeechCorrectionsSection: View {
    @Environment(\.l10n) private var l10n
    @State private var rows: [SpeechCorrection]
    @FocusState private var focused: UUID?

    init(words: [String: String] = CustomWords.load()) {
        _rows = State(initialValue: SpeechCorrection.rows(words))
    }

    var body: some View {
        Section {
            if !rows.isEmpty {
                HStack(spacing: 8) {
                    Text(l10n.string("corrections.heard", table: .settings)).frame(maxWidth: .infinity, alignment: .leading)
                    arrow.hidden()
                    Text(l10n.string("corrections.meant", table: .settings)).frame(maxWidth: .infinity, alignment: .leading)
                    removeButton {}.hidden()
                }
                .font(MonoMetrics.detailFont)
                .foregroundStyle(Mono.secondary)
                .accessibilityHidden(true)
            }
            ForEach($rows) { $row in
                HStack(spacing: 8) {
                    TextField(
                        l10n.string("corrections.heard", table: .settings), text: $row.heard,
                        prompt: Text(l10n.string("corrections.heard.example", table: .settings))
                    )
                    .focused($focused, equals: row.id)
                    arrow
                    TextField(
                        l10n.string("corrections.meant", table: .settings), text: $row.meant,
                        prompt: Text(l10n.string("corrections.meant.example", table: .settings))
                    )
                    removeButton { rows.removeAll { $0.id == row.id } }
                        .accessibilityLabel(l10n.format("corrections.remove", table: .settings, row.heard))
                }
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
            }
            Button(l10n.string("corrections.add", table: .settings)) {
                let row = SpeechCorrection()
                rows.append(row)
                // The field is there after this update.
                Task { focused = row.id }
            }
            .disabled(rows.count >= CustomWords.maxEntries)
        } header: {
            Text(l10n.string("corrections.title", table: .settings))
            Text(l10n.string("corrections.detail", table: .settings))
        } footer: {
            SettingsFootnote(l10n.string("corrections.note", table: .settings))
        }
        .onChange(of: rows) { try? CustomWords.save(SpeechCorrection.words(rows)) }
    }

    private var arrow: some View {
        Image(systemName: "arrow.right").foregroundStyle(Mono.secondary).accessibilityHidden(true)
    }

    private func removeButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: "minus.circle.fill").foregroundStyle(Mono.secondary) }
            .buttonStyle(.plain)
    }
}

/// The voices offered for replies.
enum ReplyVoices {
    struct Choice: Identifiable, Equatable {
        let id: String
        let title: String
        let language: String
        let quality: AVSpeechSynthesisVoiceQuality

        var novelty = false

        var code: String { Locale(identifier: language).language.languageCode?.identifier ?? language }
    }

    /// App names and version numbers often appear inside Chinese replies.
    static func language(of text: String) -> String {
        var han = 0, letters = 0
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            if scalar.properties.isIdeographic { han += 1 }
            letters += 1
        }
        return han > 0 && han * 5 >= letters ? "zh" : "en"
    }

    static func locale(for language: String) -> String {
        language == "zh" ? "zh-CN" : "en-US"
    }

    /// Only a quality upgrade can displace the system choice. Localized
    /// names and the order of the Settings menu never enter this comparison.
    static func automatic(for language: String, systemDefault: Choice?, choices: [Choice]) -> Choice? {
        let target = locale(for: language)
        let upgrade = choices.filter {
            !$0.novelty && $0.code == language && $0.quality.rawValue > (systemDefault?.quality.rawValue ?? 0)
        }.min {
            if $0.quality != $1.quality { return $0.quality.rawValue > $1.quality.rawValue }
            if ($0.language == target) != ($1.language == target) { return $0.language == target }
            return $0.id < $1.id
        }
        return upgrade ?? systemDefault
    }

    static func choice(_ voice: AVSpeechSynthesisVoice, l10n: L10n? = nil) -> Choice {
        Choice(id: voice.identifier, title: l10n.map { title(voice, l10n: $0) } ?? "", language: voice.language,
               quality: voice.quality, novelty: voice.voiceTraits.contains(.isNoveltyVoice))
    }

    /// A saved identifier can be available even when speechVoices() omits it.
    static func choices(
        voices: [Choice], saved: [String?], languages: [String] = Locale.preferredLanguages,
        lookup: (String) -> Choice?
    ) -> [Choice] {
        let wanted = Set((["en", "zh"] + languages).compactMap {
            Locale(identifier: $0).language.languageCode?.identifier
        })
        let ids = Set(saved.compactMap { $0 })
        var menu = voices.filter { !$0.novelty && wanted.contains($0.code) && !ids.contains($0.id) }
        menu += ids.compactMap(lookup)
        return menu.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    static func resolve<Voice>(
        for text: String, settings: VoiceSettings,
        lookup: (String) -> Voice?, automatic: (String) -> Voice?
    ) -> Voice? {
        let code = language(of: text)
        let saved = code == "zh" ? settings.chineseReplyVoice : settings.englishReplyVoice
        return saved.flatMap(lookup) ?? automatic(code)
    }

    static func systemVoice(for text: String, settings: VoiceSettings) -> AVSpeechSynthesisVoice? {
        resolve(for: text, settings: settings, lookup: AVSpeechSynthesisVoice.init(identifier:)) { code in
            let system = AVSpeechSynthesisVoice(language: locale(for: code))
            let voices = AVSpeechSynthesisVoice.speechVoices()
            let selected = automatic(
                for: code, systemDefault: system.map { choice($0) },
                choices: voices.map { choice($0) }
            )
            guard let selected, selected.id != system?.identifier else { return system }
            return voices.first { $0.identifier == selected.id } ?? system
        }
    }

    static func speakerTitle(_ index: Int, l10n: L10n) -> String {
        let key = switch index {
        case 0, 1: "reply.speaker.us"
        case 2: "reply.speaker.uk"
        default: "reply.speaker.chinese"
        }
        return l10n.format(key, table: .settings, VoiceSettings.kokoroSpeakers[index])
    }

    static func title(_ voice: AVSpeechSynthesisVoice, l10n: L10n = .english) -> String {
        let language = l10n.locale.localizedString(forIdentifier: voice.language) ?? voice.language
        // Some names carry their quality already.
        let quality = switch voice.quality {
        case .enhanced where !voice.name.contains("("): l10n.string("reply.enhanced", table: .settings)
        case .premium where !voice.name.contains("("): l10n.string("reply.premium", table: .settings)
        default: ""
        }
        return l10n.format("reply.voice.label", table: .settings, voice.name, quality, language)
    }
}

struct ReplyVoiceRows: View {
    @Environment(\.l10n) private var l10n
    let speaks: Bool
    let preview: (Bool) -> Void
    let engineChanged: () -> Void
    let showModels: () -> Void
    @State private var engine = VoiceSettings().replyEngine
    @State private var speaker = VoiceSettings().kokoroSpeakerId
    @State private var voice = VoiceSettings().englishReplyVoice
    @State private var chinese = VoiceSettings().chineseReplyVoice
    @State private var speed = VoiceSettings().replySpeed
    @State private var voices = AVSpeechSynthesisVoice.speechVoices()

    var body: some View {
        Group {
            let available = engine == .system || kokoroDirectory(modelsRoot: SkyfallCore.modelRoot()) != nil
            MonoMenuPicker(l10n.string("reply.engine", table: .settings), selection: $engine, options: [
                MonoMenuOption(l10n.string("reply.system", table: .settings), .system),
                MonoMenuOption(l10n.string("reply.kokoro", table: .settings), .kokoro),
            ])
            .onChange(of: engine) {
                VoiceSettings().replyEngine = engine
                engineChanged()
            }
            if engine == .system {
                let menu = ReplyVoices.choices(
                    voices: voices.map { ReplyVoices.choice($0, l10n: l10n) }, saved: [voice, chinese]
                ) { id in
                    AVSpeechSynthesisVoice(identifier: id).map { ReplyVoices.choice($0, l10n: l10n) }
                }
                voicePicker("reply.english", choices: menu, selection: $voice)
                    .onChange(of: voice) { VoiceSettings().englishReplyVoice = voice }
                voicePicker("reply.chinese", choices: menu, selection: $chinese)
                    .onChange(of: chinese) { VoiceSettings().chineseReplyVoice = chinese }
            } else if available {
                MonoMenuPicker(
                    l10n.string("reply.speaker", table: .settings), selection: $speaker,
                    options: VoiceSettings.kokoroSpeakers.indices.map { id in
                        MonoMenuOption(ReplyVoices.speakerTitle(id, l10n: l10n), Int32(id))
                    }
                )
                .onChange(of: speaker) { VoiceSettings().kokoroSpeakerId = speaker }
            } else {
                LabeledContent(l10n.string("models.kokoro", table: .settings)) {
                    Button(l10n.string("reply.get", table: .settings), action: showModels)
                        .accessibilityLabel(l10n.string("reply.get.label", table: .settings))
                }
            }
            LabeledContent(l10n.string("reply.speed", table: .settings)) {
                Slider(
                    value: Binding(get: { speed }, set: { speed = $0; VoiceSettings().replySpeed = $0 }),
                    in: VoiceSettings.replySpeeds
                ) {
                    Text(l10n.string("reply.speed", table: .settings))
                } minimumValueLabel: {
                    Text(l10n.string("reply.slow", table: .settings)).font(MonoMetrics.detailFont)
                } maximumValueLabel: {
                    Text(l10n.string("reply.fast", table: .settings)).font(MonoMetrics.detailFont)
                }
                .labelsHidden()
                .foregroundStyle(Mono.secondary)
                .opacity(speaks ? 1 : 0.45)
                .frame(width: 240)
            }
            if available {
                LabeledContent(l10n.string("reply.try", table: .settings)) {
                    Button(l10n.string("reply.preview", table: .settings)) { preview(false) }
                        .accessibilityLabel(l10n.string("reply.preview.english.label", table: .settings))
                    Button(l10n.string("reply.preview.chinese", table: .settings)) { preview(true) }
                }
            }
        }
        .disabled(!speaks)
        .onReceive(NotificationCenter.default.publisher(
            for: AVSpeechSynthesizer.availableVoicesDidChangeNotification
        ).receive(on: DispatchQueue.main)) { _ in voices = AVSpeechSynthesisVoice.speechVoices() }
    }

    private func voicePicker(_ key: String, choices: [ReplyVoices.Choice], selection: Binding<String?>) -> some View {
        var voices = choices.map { MonoMenuOption($0.title, Optional($0.id)) }
        if let id = selection.wrappedValue, !choices.contains(where: { $0.id == id }) {
            voices.append(MonoMenuOption(l10n.string("reply.missing", table: .settings), Optional(id)))
        }
        return MonoMenuPicker(
            l10n.string(key, table: .settings),
            detail: key == "reply.chinese" ? l10n.string("reply.more", table: .settings) : nil,
            selection: selection,
            groups: [[MonoMenuOption(l10n.string("reply.automatic", table: .settings), String?.none)], voices]
        )
    }
}

// MARK: - Privacy

struct HistorySections: View {
    @Environment(\.l10n) private var l10n
    let log: ActionLog
    let openHistory: () -> Void
    private let settings = HistorySettings()
    @State private var saves = HistorySettings().saves
    @State private var days = HistorySettings().days
    @State private var count = 0
    @State private var asked: Question?

    private enum Question {
        case clear
        case keep(days: Int, deletes: Int)
    }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { saves }, set: { saves = $0; settings.saves = $0 })) {
                Text(l10n.string("history.save", table: .settings))
                Text(l10n.string("history.save.detail", table: .settings))
            }
            MonoMenuPicker(
                l10n.string("history.keep", table: .settings), selection: Binding(get: { days }, set: keep),
                options: [MonoMenuOption(l10n.string("history.forever", table: .settings), Int?.none)]
                    + [90, 30, 7, 1].map { MonoMenuOption(dayCount($0), Optional($0)) }
            )
        } header: {
            Text(l10n.string("history.title", table: .settings))
        } footer: {
            SettingsFootnote(l10n.string("history.note", table: .settings))
        }
        Section {
            LabeledContent(entryCount(count)) {
                Button(l10n.string("history.open", table: .settings), action: openHistory)
                Button(l10n.string("history.finder", table: .settings)) {
                    NSWorkspace.shared.activateFileViewerSelecting([log.logURL])
                }
                .disabled(!FileManager.default.fileExists(atPath: log.logURL.path))
                Button(l10n.string("history.clear", table: .settings)) { asked = .clear }.disabled(count == 0)
            }
        }
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in reload() }
        .alert(title, isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }), presenting: asked) {
            question in
            Button(l10n.string("delete", table: .settings), role: .destructive) {
                switch question {
                case .clear: log.clear()
                case .keep(let days, _): apply(days)
                }
                reload()
            }
            Button(l10n.string("cancel", table: .settings), role: .cancel) {}
        } message: { _ in
            Text(l10n.string("history.irreversible", table: .settings))
        }
    }

    private func entryCount(_ count: Int) -> String {
        count == 1 ? l10n.string("history.oneEntry", table: .settings)
            : l10n.format("history.entries", table: .settings, count)
    }

    private func dayCount(_ days: Int) -> String {
        days == 1 ? l10n.string("history.oneDay", table: .settings)
            : l10n.format("history.days", table: .settings, days)
    }

    private var title: String {
        switch asked {
        case .keep(let days, let deletes):
            l10n.format("history.expire", table: .settings, entryCount(deletes), dayCount(days))
        default: l10n.string("history.deleteAll", table: .settings)
        }
    }

    private func reload() {
        count = log.entries().count
    }

    private func keep(_ new: Int?) {
        let deletes = new.map { log.countOlder(thanDays: $0) } ?? 0
        if let new, deletes > 0 {
            asked = .keep(days: new, deletes: deletes)
        } else {
            apply(new)
        }
    }

    private func apply(_ new: Int?) {
        days = new
        settings.days = new
        log.expire()
        reload()
    }
}
