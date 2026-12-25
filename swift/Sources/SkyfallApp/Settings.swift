import AppKit
import SkyfallCore
import SkyfallL10n
import SkyfallOnboarding
import SkyfallSession
import SkyfallTheme
import SwiftUI

// MARK: - Settings

/// The tabs of the Settings window, in the order of the strip.
enum SettingsTab: String, CaseIterable {
    case general, actions, pointing, cursor, voice, agents, privacy, models, about

    static let width: CGFloat = 540

    var snapshotID: String { rawValue }

    var title: String { title(l10n: .english) }

    func title(l10n: L10n) -> String {
        switch self {
        case .general: return l10n.string("tab.general", table: .settings)
        case .actions: return l10n.string("tab.actions", table: .settings)
        case .pointing: return l10n.string("tab.pointing", table: .settings)
        case .cursor: return l10n.string("tab.cursor", table: .settings)
        case .voice: return l10n.string("tab.voice", table: .settings)
        case .agents: return l10n.string("tab.agents", table: .settings)
        case .privacy: return l10n.string("tab.privacy", table: .settings)
        case .models: return l10n.string("tab.models", table: .settings)
        case .about: return l10n.string("tab.about", table: .settings)
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .actions: return "cursorarrow.click.2"
        case .pointing: return "hand.point.up.left"
        case .cursor: return "cursorarrow.rays"
        case .voice: return "mic"
        case .agents: return "terminal"
        case .privacy: return "hand.raised"
        case .models: return "cpu"
        case .about: return "info.circle"
        }
    }

    /// The whole window, title bar and strip included. The tallest one fits a
    /// 13-inch screen with its menu bar and Dock.
    var height: CGFloat {
        switch self {
        case .general, .pointing, .voice, .agents, .models: return 670
        case .actions: return 710
        case .cursor: return 676
        case .privacy: return 410
        case .about: return 540
        }
    }
}

enum ThresholdPreset: String, CaseIterable, Sendable {
    case cautious, balanced, faster

    init(threshold: Double) {
        if threshold >= 0.65 {
            self = .cautious
        } else if threshold <= 0.35 {
            self = .faster
        } else {
            self = .balanced
        }
    }

    var value: Double {
        switch self {
        case .cautious: 0.7
        case .balanced: 0.5
        case .faster: 0.3
        }
    }

    func title(l10n: L10n) -> String {
        switch self {
        case .cautious: l10n.string("suggestions.cautious", table: .settings)
        case .balanced: l10n.string("suggestions.balanced", table: .settings)
        case .faster: l10n.string("suggestions.faster", table: .settings)
        }
    }

    func subtitle(l10n: L10n) -> String {
        switch self {
        case .cautious: l10n.string("suggestions.cautious.detail", table: .settings)
        case .balanced: l10n.string("suggestions.balanced.detail", table: .settings)
        case .faster: l10n.string("suggestions.faster.detail", table: .settings)
        }
    }
}

/// Settings window preferences.
@MainActor
final class SettingsController {
    private var window: NSWindow?
    /// Keeps the panes; the strip above them is ours.
    private let tabs = NSTabViewController()
    private var header: NSHostingController<AnyView>?
    private var refreshPanes: [() -> Void] = []
    private let launchPreference = UILanguagePreference.load()

    var l10n: L10n {
        didSet {
            agentsModel.l10n = l10n
            guard let window, l10n != oldValue else { return }
            window.title = l10n.string("window.settings", table: .settings)
            for (tab, item) in zip(SettingsTab.allCases, tabs.tabViewItems) {
                item.label = tab.title(l10n: l10n)
                item.viewController?.title = item.label
            }
            refreshHeader()
            refresh()
        }
    }
    var onRelaunch: (() -> Void)?
    var canRelaunch: (() -> Bool)?

    private let echoSettings: VoiceSettings

    init(l10n: L10n = .english, echoSettings: VoiceSettings = VoiceSettings()) {
        self.l10n = l10n
        self.echoSettings = echoSettings
        speakReplies = echoSettings.speakReplies
        ignoresMacSound = echoSettings.ignoresMacSound
        agentsModel = AgentsModel(l10n: l10n)
    }

    var threshold: Double = UserDefaults.standard.object(forKey: "skyfall.confidenceThreshold") as? Double ?? 0.5 {
        didSet { UserDefaults.standard.set(threshold, forKey: "skyfall.confidenceThreshold") }
    }
    var micEnabled: Bool = VoiceSettings().voiceInput
    var onEchoCancellationChange: (() -> Void)?
    var onRepliesDisabled: (() -> Void)?
    var speakReplies: Bool {
        didSet {
            changeEcho { $0.speakReplies = speakReplies }
            if oldValue && !speakReplies { onRepliesDisabled?() }
        }
    }
    var ignoresMacSound: Bool {
        didSet { changeEcho { $0.ignoresMacSound = ignoresMacSound } }
    }

    /// The microphone restarts only when the two switches together change it.
    private func changeEcho(_ change: (VoiceSettings) -> Void) {
        let settings = echoSettings
        let before = settings.cancelsEcho
        change(settings)
        if settings.cancelsEcho != before { onEchoCancellationChange?() }
    }
    var confirmAppLaunches = UserDefaults.standard.bool(forKey: "skyfall.confirmAppLaunches") {
        didSet { UserDefaults.standard.set(confirmAppLaunches, forKey: "skyfall.confirmAppLaunches") }
    }
    var confirmRoutineActions = UserDefaults.standard.bool(forKey: "skyfall.confirmRoutineActions") {
        didSet { UserDefaults.standard.set(confirmRoutineActions, forKey: "skyfall.confirmRoutineActions") }
    }
    var cursor = CursorLook.load() {
        didSet { cursor.save() }
    }
    var pointing = PointingSettings.load() {
        didSet { pointing.save() }
    }
    var agents = AgentSettings.load() {
        didSet { agents.save() }
    }
    let agentsModel: AgentsModel
    var policy: ActingPolicy = LiveSettings().policy
    var demoMode = false
    var activation: VoiceActivation = VoiceSettings().activation {
        didSet { VoiceSettings().activation = activation }
    }
    var holdToTalk: Bool { activation == .holdToTalk }
    var onIdleBarChange: (() -> Void)?
    var idleBar = IdleBar.saved() {
        didSet { idleBar.save() }
    }
    var typeShortcut = TypeShortcut.saved() {
        didSet { typeShortcut.save() }
    }
    var voiceEngine: VoiceEngineKind = VoiceSettings().engine {
        didSet { VoiceSettings().engine = voiceEngine }
    }
    var fasterAnswers = ModelSettings().fasterAnswers {
        didSet { ModelSettings().fasterAnswers = fasterAnswers }
    }
    var lastActionMs: Double?
    var medianActionMs: Double?
    var onThresholdChange: ((Double) -> Void)?
    var onMicToggle: ((Bool) -> Void)?
    var onConfirmationPreferencesChange: ((Bool, Bool) -> Void)?
    var onPolicyChange: ((ActingPolicy) -> Void)?
    var onCursorChange: ((CursorLook) -> Void)?
    var onPointingChange: ((PointingSettings) -> Void)?
    var onAgentsChange: ((AgentSettings) -> Void)?
    var onCheckForUpdates: (() -> Void)?
    var onActivationChange: ((VoiceActivation) -> Void)?
    var onTypeShortcutChange: ((TypeShortcut) -> Void)?
    var onVoiceEngineChange: ((VoiceEngineKind) -> Void)?
    var onFasterAnswersChange: (() -> Void)?
    var onInputDeviceChange: (() -> Void)?
    var onSpeechLanguageChange: (() -> Void)?
    var onPreviewVoice: ((Bool) -> Void)?
    var onReplyEngineChange: (() -> Void)?
    var onMicrophoneAllowed: (() -> Void)?
    var onOpenHistory: (() -> Void)?
    /// For the input level.
    var store = SnapshotStore()
    /// Setup and the downloaded models (nil when the app launched without
    /// onboarding, e.g. demo/focus-test).
    var models: OnboardingController?

    /// The window a one-time explanation sheet attaches to.
    var sheetWindow: NSWindow? {
        window
    }

    /// Every tab shows the current values, also the ones not on screen.
    func refresh() {
        for refreshPane in refreshPanes { refreshPane() }
    }

    /// The tab the window shows, now or when it opens.
    func select(_ tab: SettingsTab) {
        makeWindowIfNeeded()
        tabs.selectedTabViewItemIndex = SettingsTab.allCases.firstIndex(of: tab) ?? 0
        refreshHeader()
        fitWindow()
    }

    func show() {
        makeWindowIfNeeded()
        models?.reconcileStatuses()
        refresh()
        fitWindow()
        guard let window else { return }
        WindowPresence.track(window, l10n: l10n)
        window.makeKeyAndOrderFront(nil)
    }

    var selectedTab: SettingsTab {
        let index = tabs.selectedTabViewItemIndex
        return SettingsTab.allCases.indices.contains(index) ? SettingsTab.allCases[index] : .general
    }

    /// What the strip says, in its order.
    var tabLabels: [String] { tabs.tabViewItems.map(\.label) }

    private func makeWindowIfNeeded() {
        guard window == nil else { return }
        tabs.tabStyle = .unspecified
        tabs.canPropagateSelectedChildViewControllerTitle = false
        for tab in SettingsTab.allCases {
            let host = NSHostingController(rootView: makePane(tab))
            // A fixed size for each tab: longer content scrolls.
            host.sizingOptions = []
            host.safeAreaRegions = []
            let item = NSTabViewItem(viewController: host)
            item.label = tab.title(l10n: l10n)
            host.title = item.label
            tabs.addTabViewItem(item)
            refreshPanes.append { [weak self, weak host] in
                guard let self else { return }
                host?.rootView = self.makePane(tab)
            }
        }
        let header = NSHostingController(rootView: AnyView(EmptyView()))
        header.sizingOptions = []
        // It lies under the transparent title bar.
        header.safeAreaRegions = []
        self.header = header
        refreshHeader()

        let window = NSWindow(contentViewController: SettingsRootController(header: header, panes: tabs))
        window.title = l10n.string("window.settings", table: .settings)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(Mono.surface)
        window.titlebarAppearsTransparent = true
        // The header draws the title, in gray and in the place of the design.
        window.titleVisibility = .hidden
        // Empty: it makes the title bar as high as the design's.
        let toolbar = NSToolbar()
        toolbar.allowsDisplayModeCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        // Tab goes from the strip into the pane.
        window.autorecalculatesKeyViewLoop = true
        self.window = window
        fitWindow()
        window.center()
    }

    /// The size of the chosen tab, with the title bar staying where it is.
    private func fitWindow() {
        guard let window else { return }
        var frame = window.frame
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame
        let height = min(selectedTab.height, screen?.height ?? .infinity)
        guard frame.size != NSSize(width: SettingsTab.width, height: height) else { return }
        frame.origin.y += frame.height - height
        frame.size = NSSize(width: SettingsTab.width, height: height)
        if let screen, window.isVisible { frame.origin.y = max(frame.origin.y, screen.minY) }
        let animates = window.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        window.setFrame(frame, display: true, animate: animates)
    }

    private func refreshHeader() {
        header?.rootView = AnyView(makeHeader(selectedTab, labels: tabLabels))
    }

    private func makeHeader(_ tab: SettingsTab, labels: [String]) -> some View {
        SettingsHeader(
            title: l10n.string("window.settings", table: .settings), labels: labels, selected: tab,
            select: { [weak self] in self?.select($0) }
        )
    }

    /// One tab as the window shows it, for the snapshots.
    func snapshotView(_ tab: SettingsTab) -> some View {
        VStack(spacing: 0) {
            makeHeader(tab, labels: SettingsTab.allCases.map { $0.title(l10n: l10n) })
            makePane(tab)
        }
        .background(Mono.surface)
    }

    private func makePane(_ tab: SettingsTab) -> some View {
        SettingsPane(
            tab: tab,
            launchPreference: launchPreference,
            canRelaunch: { [weak self] in
                guard let self, self.onRelaunch != nil || self.models != nil else { return false }
                return self.canRelaunch?() != false
            },
            onRelaunch: { [weak self] in
                guard let self, self.canRelaunch?() != false else { return }
                if let onRelaunch = self.onRelaunch {
                    onRelaunch()
                } else {
                    self.models?.permissions.relaunch()
                }
            },
            threshold: Binding(get: { self.threshold }, set: {
                self.threshold = $0
                self.onThresholdChange?($0)
                self.refresh()
            }),
            micEnabled: Binding(get: { self.micEnabled }, set: {
                self.micEnabled = $0
                self.onMicToggle?($0)
                self.refresh()
            }),
            speakReplies: Binding(get: { self.speakReplies }, set: {
                self.speakReplies = $0
                // The controller is a plain class: without an explicit
                // refresh the switch would not repaint and would snap back.
                self.refresh()
            }),
            ignoresMacSound: Binding(get: { self.ignoresMacSound }, set: {
                self.ignoresMacSound = $0
                self.refresh()
            }),
            confirmAppLaunches: Binding(get: { self.confirmAppLaunches }, set: {
                self.confirmAppLaunches = $0
                self.onConfirmationPreferencesChange?($0, self.confirmRoutineActions)
                self.refresh()
            }),
            confirmRoutineActions: Binding(get: { self.confirmRoutineActions }, set: {
                self.confirmRoutineActions = $0
                self.onConfirmationPreferencesChange?(self.confirmAppLaunches, $0)
                self.refresh()
            }),
            policy: Binding(get: { self.policy }, set: { self.onPolicyChange?($0) }),
            cursor: Binding(get: { self.cursor }, set: {
                self.cursor = $0
                self.onCursorChange?($0)
                self.refresh()
            }),
            pointing: Binding(get: { self.pointing }, set: {
                self.pointing = $0
                self.onPointingChange?($0)
                self.refresh()
            }),
            agents: Binding(get: { self.agents }, set: {
                self.agents = $0
                self.onAgentsChange?($0)
                self.refresh()
            }),
            agentsModel: agentsModel,
            allowedApps: LiveSettings().allowedApps,
            onRemoveAllowedApp: { [weak self] bundleId in
                LiveSettings().removeAllowedApp(bundleId: bundleId)
                self?.refresh()
            },
            blockedApps: LiveSettings().blockedApps,
            onBlockApp: { [weak self] bundleId, name in
                LiveSettings().blockApp(bundleId: bundleId, name: name)
                self?.refresh()
            },
            onUnblockApp: { [weak self] bundleId in
                LiveSettings().unblockApp(bundleId: bundleId)
                self?.refresh()
            },
            checksForUpdates: Binding(get: { UpdateModel.checksAutomatically }, set: {
                UpdateModel.checksAutomatically = $0
                self.refresh()
            }),
            onCheckForUpdates: { [weak self] in self?.onCheckForUpdates?() },
            activation: Binding(get: { self.activation }, set: {
                self.activation = $0
                self.onActivationChange?($0)
                self.refresh()
            }),
            wakesOnNameAlone: Binding(get: { VoiceSettings().wakesOnNameAlone }, set: {
                VoiceSettings().wakesOnNameAlone = $0
                self.refresh()
            }),
            staysAwakeSeconds: Binding(get: { VoiceSettings().staysAwakeSeconds }, set: {
                VoiceSettings().staysAwakeSeconds = $0
                self.refresh()
            }),
            idleBar: Binding(get: { self.idleBar }, set: {
                self.idleBar = $0
                self.onIdleBarChange?()
                self.refresh()
            }),
            typeShortcut: Binding(get: { self.typeShortcut }, set: {
                self.typeShortcut = $0
                self.onTypeShortcutChange?($0)
                self.refresh()
            }),
            voiceEngine: Binding(get: { self.voiceEngine }, set: {
                self.voiceEngine = $0
                self.onVoiceEngineChange?($0)
                self.refresh()
            }),
            fasterAnswers: Binding(get: { self.fasterAnswers }, set: {
                self.fasterAnswers = $0
                self.onFasterAnswersChange?()
                self.refresh()
            }),
            lastActionMs: lastActionMs,
            medianActionMs: medianActionMs,
            demoMode: demoMode,
            library: models,
            store: store,
            isOnScreen: { [weak self] in self?.window?.isVisible ?? false },
            onInputDeviceChange: { [weak self] in self?.onInputDeviceChange?() },
            onSpeechLanguageChange: { [weak self] in self?.onSpeechLanguageChange?() },
            onPreviewVoice: { [weak self] in self?.onPreviewVoice?($0) },
            onReplyEngineChange: { [weak self] in self?.onReplyEngineChange?() },
            showModels: { [weak self] in self?.select(.models) },
            onMicrophoneAllowed: { [weak self] in self?.onMicrophoneAllowed?() },
            onOpenHistory: { [weak self] in self?.onOpenHistory?() }
        )
        .skyfallLocalization(l10n)
    }
}

/// The header of the Settings window over the pane of the chosen tab.
private final class SettingsRootController: NSViewController {
    private let header: NSViewController
    private let panes: NSViewController

    init(header: NSViewController, panes: NSViewController) {
        self.header = header
        self.panes = panes
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: SettingsTab.width, height: SettingsTab.general.height))
        for child in [header, panes] {
            addChild(child)
            child.view.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child.view)
            NSLayoutConstraint.activate([
                child.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                child.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ])
        }
        NSLayoutConstraint.activate([
            header.view.topAnchor.constraint(equalTo: view.topAnchor),
            header.view.heightAnchor.constraint(equalToConstant: SettingsHeader.height),
            panes.view.topAnchor.constraint(equalTo: header.view.bottomAnchor),
            panes.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }
}

/// The title and the tabs, above every pane.
struct SettingsHeader: View {
    /// Down to the lower edge of the strip.
    static let height: CGFloat = 120
    static let tabWidth = (SettingsTab.width - 2 * MonoMetrics.margin - 2 * padding) / CGFloat(SettingsTab.allCases.count)
    private static let padding: CGFloat = 4

    let title: String
    /// In the order of the tabs.
    let labels: [String]
    let selected: SettingsTab
    let select: (SettingsTab) -> Void
    @FocusState private var focused: SettingsTab?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Mono.secondary.opacity(0.8))
                // Beside the traffic lights, on their line.
                .padding(.leading, 108 - MonoMetrics.margin)
                .frame(height: 51)
                // The window says it already.
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            strip
        }
        .padding(.horizontal, MonoMetrics.margin)
        .frame(width: SettingsTab.width, height: Self.height)
        .monoWindowContent()
    }

    private var strip: some View {
        HStack(spacing: 0) {
            ForEach(Array(zip(SettingsTab.allCases, labels)), id: \.0) { tab, label in
                button(tab, label)
            }
        }
        .padding(Self.padding)
        .monoHairline(cornerRadius: Mono.groupRadius)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: selected)
        .onMoveCommand { direction in
            switch direction {
            case .left: move(-1)
            case .right: move(1)
            default: break
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
        .accessibilityLabel(title)
    }

    private func button(_ tab: SettingsTab, _ label: String) -> some View {
        let index = SettingsTab.allCases.firstIndex(of: tab) ?? 0
        return Button { select(tab) } label: { SettingsTabLabel(symbol: tab.symbol, title: label) }
            .buttonStyle(TabStyle(isSelected: tab == selected))
            .focused($focused, equals: tab)
            // Command-1 is the first tab.
            .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
            .accessibilityLabel(label)
            .accessibilityAddTraits(tab == selected ? .isSelected : [])
    }

    /// The arrow keys go to the tab beside the focused one.
    private func move(_ step: Int) {
        let tabs = SettingsTab.allCases
        guard let index = tabs.firstIndex(of: focused ?? selected), tabs.indices.contains(index + step) else { return }
        focused = tabs[index + step]
        select(tabs[index + step])
    }

    private struct TabStyle: ButtonStyle {
        let isSelected: Bool

        func makeBody(configuration: Configuration) -> some View {
            let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
            configuration.label
                .foregroundStyle(isSelected ? Mono.accent : Mono.primary.opacity(0.78))
                .background(shape.fill(isSelected ? Mono.selected : .clear))
                .brightness(configuration.isPressed ? 0.1 : 0)
                .contentShape(shape)
                .contentShape(.focusEffect, shape)
        }
    }
}

/// The picture and the name in one tab.
struct SettingsTabLabel: View {
    static let size: CGFloat = 10
    /// "Prywatność" is a little wider than a ninth of the strip.
    static let smallestScale: CGFloat = 0.9

    let symbol: String
    let title: String

    var body: some View {
        VStack(spacing: 3.5) {
            Image(systemName: symbol).font(.system(size: 16)).frame(height: 20)
            Text(title)
                .font(.system(size: Self.size, weight: .medium))
                .lineLimit(1)
                .allowsTightening(true)
                .minimumScaleFactor(Self.smallestScale)
                .padding(.horizontal, 1)
        }
        .padding(.top, 7)
        .frame(width: SettingsHeader.tabWidth, height: 50, alignment: .top)
    }
}

private struct DemoAppEntry: Identifiable {
    let name: String
    let bundleId: String
    var id: String { bundleId }
    var icon: NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

/// One tab of the Settings window.
private struct SettingsPane: View {
    @Environment(\.l10n) private var l10n
    let tab: SettingsTab
    let launchPreference: UILanguagePreference
    let canRelaunch: () -> Bool
    let onRelaunch: () -> Void
    @Binding var threshold: Double
    @Binding var micEnabled: Bool
    @Binding var speakReplies: Bool
    @Binding var ignoresMacSound: Bool
    @Binding var confirmAppLaunches: Bool
    @Binding var confirmRoutineActions: Bool
    @Binding var policy: ActingPolicy
    @Binding var cursor: CursorLook
    @Binding var pointing: PointingSettings
    @Binding var agents: AgentSettings
    let agentsModel: AgentsModel
    let allowedApps: [String: String]
    let onRemoveAllowedApp: (String) -> Void
    let blockedApps: [String: String]
    let onBlockApp: (String, String) -> Void
    let onUnblockApp: (String) -> Void
    @Binding var checksForUpdates: Bool
    let onCheckForUpdates: () -> Void
    @Binding var activation: VoiceActivation
    @Binding var wakesOnNameAlone: Bool
    @Binding var staysAwakeSeconds: Double
    @Binding var idleBar: IdleBar
    @Binding var typeShortcut: TypeShortcut
    @Binding var voiceEngine: VoiceEngineKind
    @Binding var fasterAnswers: Bool
    let lastActionMs: Double?
    let medianActionMs: Double?
    let demoMode: Bool
    let library: OnboardingController?
    let store: SnapshotStore
    let isOnScreen: () -> Bool
    let onInputDeviceChange: () -> Void
    let onSpeechLanguageChange: () -> Void
    let onPreviewVoice: (Bool) -> Void
    let onReplyEngineChange: () -> Void
    let showModels: () -> Void
    let onMicrophoneAllowed: () -> Void
    let onOpenHistory: () -> Void

    @State private var advancedThreshold = false
    @State private var languagePreference = UILanguagePreference.load()

    private var demoApps: [DemoAppEntry] {
        [
            DemoAppEntry(name: l10n.string("demo.finder", table: .settings), bundleId: "com.apple.finder"),
            DemoAppEntry(name: l10n.string("demo.safari", table: .settings), bundleId: "com.apple.Safari"),
            DemoAppEntry(name: l10n.string("demo.mail", table: .settings), bundleId: "com.apple.mail"),
            DemoAppEntry(name: l10n.string("demo.calendar", table: .settings), bundleId: "com.apple.iCal"),
            DemoAppEntry(name: l10n.string("demo.music", table: .settings), bundleId: "com.apple.Music"),
            DemoAppEntry(name: l10n.string("demo.maps", table: .settings), bundleId: "com.apple.Maps"),
            DemoAppEntry(name: l10n.string("demo.notes", table: .settings), bundleId: "com.apple.Notes"),
            DemoAppEntry(name: l10n.string("demo.photos", table: .settings), bundleId: "com.apple.Photos"),
        ]
    }

    private var preset: ThresholdPreset { ThresholdPreset(threshold: threshold) }

    var body: some View {
        Form {
            switch tab {
            case .general: general
            case .actions: actions
            case .pointing: PointingSections(pointing: $pointing)
            case .cursor: CursorSections(look: $cursor)
            case .voice: voice
            case .agents: AgentsSections(agents: $agents, model: agentsModel)
            case .privacy: HistorySections(log: .shared, openHistory: onOpenHistory)
            case .models: models
            case .about: about
            }
        }
        .formStyle(MonoFormStyle())
        .monoWindowContent()
    }

    // MARK: General

    private var interfaceLanguage: some View {
        Section {
            MonoMenuPicker(l10n.string("language.title", table: .settings), selection: Binding(
                get: { languagePreference },
                set: { preference in
                    languagePreference = preference
                    preference.save()
                }
            ), options: [MonoMenuOption(l10n.string("language.system", table: .settings), UILanguagePreference.system)]
                + UILanguage.available.map { MonoMenuOption($0.nativeName, .language($0)) })
            if languagePreference != launchPreference
                || L10n.resolved(preference: languagePreference).language != l10n.language {
                LabeledContent(l10n.string("language.notice", table: .settings)) {
                    // Work can finish while the window stays open.
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Button(l10n.string("language.relaunch", table: .settings), action: onRelaunch)
                            .disabled(!canRelaunch())
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var general: some View {
        if demoMode { demo }
        interfaceLanguage
        if let library {
            StartAtLoginSection(state: library.state)
            PermissionsSection(
                permissions: library.permissions, isOnScreen: isOnScreen, onMicrophoneAllowed: onMicrophoneAllowed
            )
        }
        Section(l10n.string("suggestions.title", table: .settings)) {
            VStack(alignment: .leading, spacing: 10) {
                Text(l10n.string("suggestions.detail", table: .settings))
                    .font(MonoMetrics.detailFont)
                    .foregroundStyle(Mono.secondary)
                HStack(spacing: 11) {
                    ForEach(ThresholdPreset.allCases, id: \.self, content: presetButton)
                }
            }
            DisclosureGroup(l10n.string("suggestions.advanced", table: .settings), isExpanded: $advancedThreshold) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Slider(value: $threshold, in: 0.3...0.95, step: 0.05)
                            .labelsHidden()
                            .accessibilityLabel(l10n.string("suggestions.confidence", table: .settings))
                        Text(l10n.format("suggestions.value", table: .settings, threshold))
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(Mono.secondary)
                            .frame(width: 42, alignment: .trailing)
                    }
                    Text(l10n.string("suggestions.hint", table: .settings))
                        .font(MonoMetrics.detailFont)
                        .foregroundStyle(Mono.secondary)
                }
            }
        }
        Section(l10n.string("idleBar.title", table: .settings)) {
            MonoMenuPicker(
                l10n.string("idleBar.when", table: .settings), detail: idleBar.detail(l10n: l10n), selection: $idleBar,
                options: IdleBar.allCases.map { MonoMenuOption($0.title(l10n: l10n), $0) }
            )
        }
        Section(l10n.string("shortcuts.title", table: .settings)) {
            MonoMenuPicker(
                l10n.string("shortcuts.type", table: .settings), detail: l10n.string("shortcuts.detail", table: .settings),
                selection: $typeShortcut, options: TypeShortcut.allCases.map { MonoMenuOption($0.title(l10n: l10n), $0) }
            )
            MonoValueRow(title: l10n.string("shortcuts.hold", table: .settings), value: l10n.string("shortcuts.hold.keys", table: .settings))
            MonoValueRow(title: l10n.string("shortcuts.cancel", table: .settings), value: l10n.string("shortcuts.cancel.keys", table: .settings))
            MonoValueRow(title: l10n.string("shortcuts.stop", table: .settings), value: l10n.string("shortcuts.stop.keys", table: .settings))
            MonoValueRow(title: l10n.string("history.title", table: .settings), value: l10n.string("shortcuts.history", table: .settings))
        }
    }

    private var demo: some View {
        Section {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 4), spacing: 16) {
                ForEach(demoApps) { app in
                    VStack(spacing: 6) {
                        if let icon = app.icon {
                            Image(nsImage: icon)
                                .resizable()
                                .frame(width: 44, height: 44)
                        }
                        Text(app.name)
                            .font(.caption2)
                            .foregroundStyle(Mono.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        } header: {
            Text(l10n.string("demo.title", table: .settings))
            Text(l10n.string("demo.detail", table: .settings))
        }
    }

    // MARK: Actions

    @ViewBuilder
    private var actions: some View {
        Section {
            Picker(l10n.string("actions.title", table: .settings), selection: $policy) {
                ForEach(ActingPolicy.allCases, id: \.self) { choice in
                    MonoRadioLabel(title: policyTitle(choice), isFirst: choice == ActingPolicy.allCases.first).tag(choice)
                }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            // The options bring some of the row's own space.
            .padding(.vertical, 11 - MonoMetrics.rowPadding - 8)
            if policy == .neverAsk {
                Label(
                    l10n.string("actions.warning", table: .settings),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(MonoMetrics.detailFont)
                .foregroundStyle(Mono.warning)
            }
        } header: {
            Text(l10n.string("actions.title", table: .settings))
        } footer: {
            footnote(l10n.string("actions.pause", table: .settings), symbol: "hand.raised")
        }
        if policy == .ask, !allowedApps.isEmpty {
            Section(l10n.string("actions.allowed", table: .settings)) {
                ForEach(allowedApps.sorted { $0.value < $1.value }, id: \.key) { bundleId, name in
                    LabeledContent(name) {
                        Button(l10n.string("remove", table: .settings)) { onRemoveAllowedApp(bundleId) }
                            .controlSize(.small)
                            .accessibilityLabel(l10n.format("actions.stopAllowing", table: .settings, name))
                    }
                }
            }
        }
        BlockedAppsSection(apps: blockedApps, block: onBlockApp, unblock: onUnblockApp)
        Section {
            Group {
                Toggle(l10n.string("actions.switch", table: .settings), isOn: $confirmAppLaunches)
                Toggle(l10n.string("actions.routine", table: .settings), isOn: $confirmRoutineActions)
            }
            .disabled(policy == .neverAsk)
        } header: {
            Text(l10n.string("actions.confirm", table: .settings))
        } footer: {
            if policy == .neverAsk {
                footnote(l10n.string("actions.disabled", table: .settings), symbol: "lock.open")
            } else {
                footnote(l10n.string("actions.detail", table: .settings), symbol: "lock.shield")
            }
        }
    }

    private func policyTitle(_ policy: ActingPolicy) -> String {
        switch policy {
        case .ask: l10n.string("actions.ask", table: .settings)
        case .showOnly: l10n.string("actions.showOnly", table: .settings)
        case .always: l10n.string("actions.always", table: .settings)
        case .neverAsk: l10n.string("actions.neverAsk", table: .settings)
        }
    }

    // MARK: Voice

    @ViewBuilder
    private var voice: some View {
        Section {
            Toggle(l10n.string("voice.input", table: .settings), isOn: $micEnabled)
            MicrophoneRows(store: store, onChange: onInputDeviceChange)
            IgnoreMacSoundRow(store: store, speakReplies: speakReplies, isOn: $ignoresMacSound)
        }
        ListeningSections(
            activation: $activation, nameAlone: $wakesOnNameAlone, staysAwakeSeconds: $staysAwakeSeconds
        )
        .disabled(!micEnabled)
        Section(l10n.string("voice.speech", table: .settings)) {
            MonoMenuPicker(
                l10n.string("voice.engine", table: .settings),
                detail: l10n.string(
                    voiceEngine == .parakeet ? "voice.parakeet.detail" : "voice.apple.detail", table: .settings
                ),
                selection: $voiceEngine,
                options: VoiceEngineKind.allCases.map { kind in
                    MonoMenuOption(
                        l10n.string(kind == .parakeet ? "voice.parakeet" : "voice.apple", table: .settings), kind
                    )
                }
            )
            SpeechLanguageRow(engine: voiceEngine, onChange: onSpeechLanguageChange)
        }
        Section(l10n.string("voice.replies", table: .settings)) {
            Toggle(isOn: $speakReplies) {
                Text(l10n.string("voice.speak", table: .settings))
                Text(l10n.string("voice.speak.detail", table: .settings))
            }
            ReplyVoiceRows(
                speaks: speakReplies, preview: onPreviewVoice, engineChanged: onReplyEngineChange,
                showModels: showModels
            )
        }
        SpeechCorrectionsSection()
    }

    // MARK: Models

    @ViewBuilder
    private var models: some View {
        if let library {
            ModelsSections(controller: library, state: library.state)
        } else {
            Section(l10n.string("models.downloads", table: .settings)) {
                Text(l10n.string("models.demo", table: .settings)).foregroundStyle(Mono.secondary)
            }
        }
        Section {
            Toggle(isOn: $fasterAnswers) {
                Text(l10n.string("performance.faster", table: .settings))
                Text(l10n.string("performance.faster.detail", table: .settings))
            }
            if let lastActionMs, let medianActionMs {
                MonoValueRow(title: l10n.string("performance.last", table: .settings), value: duration(lastActionMs))
                MonoValueRow(title: l10n.string("performance.median", table: .settings), value: duration(medianActionMs))
            } else {
                Text(l10n.string("performance.empty", table: .settings))
                    .foregroundStyle(Mono.secondary)
            }
        } header: {
            Text(l10n.string("performance.title", table: .settings))
        } footer: {
            if lastActionMs != nil {
                footnote(l10n.string("performance.detail", table: .settings))
            }
        }
    }

    // MARK: About

    @ViewBuilder
    private var about: some View {
        Section {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 56, height: 56)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.string("app.name", table: .settings)).font(.title2.weight(.semibold))
                    if let version = UpdateModel.installedVersion {
                        Text(l10n.format("about.version", table: .settings, version)).foregroundStyle(Mono.secondary)
                    }
                }
            }
        }
        Section(l10n.string("about.updates", table: .settings)) {
            Toggle(isOn: $checksForUpdates) {
                Text(l10n.string("about.auto", table: .settings))
                Text(l10n.string("about.auto.detail", table: .settings))
            }
            LabeledContent(l10n.string("about.check", table: .settings)) {
                Button(l10n.string("about.checkNow", table: .settings)) { onCheckForUpdates() }
            }
        }
        if let library {
            Section(l10n.string("about.setup", table: .settings)) {
                LabeledContent {
                    Button(l10n.string("about.again", table: .settings)) { library.rerun() }
                        .accessibilityLabel(l10n.string("about.again.label", table: .settings))
                } label: {
                    Text(l10n.string("about.onboarding", table: .settings))
                    Text(l10n.string("about.onboarding.detail", table: .settings))
                }
            }
        }
    }

    // MARK: Pieces

    private func presetButton(_ option: ThresholdPreset) -> some View {
        Button {
            threshold = option.value
        } label: {
            VStack(spacing: 3) {
                Text(option.title(l10n: l10n)).fontWeight(.semibold)
                Text(option.subtitle(l10n: l10n)).font(MonoMetrics.detailFont).foregroundStyle(Mono.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
        }
        .buttonStyle(MonoCardStyle(isSelected: preset == option))
        .accessibilityAddTraits(preset == option ? .isSelected : [])
    }

    private func footnote(_ text: String, symbol: String? = nil) -> some View {
        SettingsFootnote(text, symbol: symbol)
    }

    private func duration(_ milliseconds: Double) -> String {
        milliseconds >= 1_000
            ? l10n.format("duration.seconds", table: .settings, milliseconds / 1_000)
            : l10n.format("duration.milliseconds", table: .settings, milliseconds)
    }
}

/// The download rows of the Models tab, one section per package.
private struct ModelsSections: View {
    @Environment(\.l10n) private var l10n
    let controller: OnboardingController
    /// Downloads publish here, from Settings and from setup alike.
    @ObservedObject var state: OnboardingState
    @State private var removing: ModelPackage?

    var body: some View {
        ForEach(controller.packages) { package in
            Section(l10n.string("models.\(package.id)", table: .settings)) {
                row(package, status: controller.status(of: package))
            }
        }
        .alert(
            l10n.format("models.remove.title", table: .settings, removing.map(title) ?? ""),
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { package in
            Button(l10n.string("remove", table: .settings), role: .destructive) { controller.remove(package) }
            Button(l10n.string("cancel", table: .settings), role: .cancel) {}
        } message: { package in
            Text(l10n.format(
                "models.remove.\(package.id)",
                table: .settings, size(package.bytes)
            ))
        }
    }

    @ViewBuilder
    private func row(_ package: ModelPackage, status: ModelPackageStatus) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(package))
                    Text(l10n.string("models.\(package.id).detail", table: .settings))
                        .font(MonoMetrics.detailFont)
                        .foregroundStyle(Mono.secondary)
                }
                Spacer()
                actions(package, status: status)
            }
            switch status {
            case .downloading(let received):
                ProgressView(value: Double(received), total: Double(max(package.bytes, 1)))
                    .accessibilityLabel(l10n.format("models.progress", table: .settings, title(package)))
            case .finishing:
                ProgressView().progressViewStyle(.linear)
                    .accessibilityLabel(l10n.format("models.checking", table: .settings, title(package)))
            default:
                EmptyView()
            }
            HStack(spacing: 8) {
                statusLine(package, status: status)
                Spacer()
                licenses(package)
            }
            .font(MonoMetrics.detailFont)
        }
        if needsTerms(package), status != .installed {
            Toggle(l10n.format("models.accept", table: .settings, package.artifacts.first?.license ?? ""), isOn: Binding(
                get: { state.acceptedTerms }, set: { state.setAcceptedTerms($0) }
            ))
            .toggleStyle(.checkbox)
        }
    }

    @ViewBuilder
    private func actions(_ package: ModelPackage, status: ModelPackageStatus) -> some View {
        let name = title(package)
        let blocked = needsTerms(package) && !state.acceptedTerms
        switch status {
        case .notInstalled:
            Button(l10n.string("models.download", table: .settings)) { controller.startDownload(package) }
                .disabled(blocked)
                .accessibilityLabel(l10n.format("models.download.label", table: .settings, name))
        case .queued:
            Button(l10n.string("cancel", table: .settings)) { controller.cancelQueued(package) }
                .accessibilityLabel(l10n.format("models.cancel.label", table: .settings, name))
        case .partial, .failed:
            Button(l10n.string("models.discard", table: .settings)) { controller.remove(package) }
                .disabled(state.isDownloading)
                .accessibilityLabel(l10n.format("models.discard.label", table: .settings, name))
            Button(l10n.string(isFailed(status) ? "retry" : "models.resume", table: .settings)) {
                controller.startDownload(package)
            }
            .disabled(blocked)
            .accessibilityLabel(l10n.format("models.resume.label", table: .settings, name))
        case .downloading, .finishing:
            Button(l10n.string("models.pause", table: .settings)) { controller.manager.pause() }
                .disabled(status == .finishing)
                .accessibilityLabel(l10n.format("models.pause.label", table: .settings, name))
        case .installed:
            Button(l10n.string("models.remove", table: .settings)) { removing = package }
                .disabled(state.isDownloading)
                .accessibilityLabel(l10n.format("remove.label", table: .settings, name))
        }
    }

    @ViewBuilder
    private func statusLine(_ package: ModelPackage, status: ModelPackageStatus) -> some View {
        switch status {
        case .notInstalled:
            Text(l10n.format("models.notInstalled", table: .settings, size(package.bytes))).foregroundStyle(Mono.secondary)
        case .queued:
            Text(l10n.format("models.queued", table: .settings, size(package.bytes))).foregroundStyle(Mono.secondary)
        case .downloading(let received):
            Text(progressText(package, received: received)).foregroundStyle(Mono.secondary).monospacedDigit()
        case .finishing:
            Text(l10n.string("models.finishing", table: .settings)).foregroundStyle(Mono.secondary)
        case .partial(let received):
            Text(l10n.format("models.paused", table: .settings, size(received), size(package.bytes))).foregroundStyle(Mono.secondary)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Mono.warning)
        case .installed:
            Label(l10n.format("models.installed", table: .settings, size(package.bytes)), systemImage: "checkmark.circle.fill")
                .foregroundStyle(Mono.primary)
        }
    }

    @ViewBuilder
    private func licenses(_ package: ModelPackage) -> some View {
        if package.artifacts.count == 1, let only = package.artifacts.first, let url = URL(string: only.licenseURL) {
            Link(l10n.string("models.license", table: .settings), destination: url)
                .buttonStyle(.plain)
                .foregroundStyle(Mono.secondary)
                .underline()
                .pointerStyle(.link)
        } else {
            Menu(l10n.string("models.licenses", table: .settings)) {
                ForEach(package.artifacts) { artifact in
                    if let url = URL(string: artifact.licenseURL) {
                        Link(l10n.format("models.license.label", table: .settings, artifact.name, artifact.license), destination: url)
                    }
                }
            }
            .menuStyle(.borderlessButton)
            .tint(Mono.secondary)
            .fixedSize()
        }
    }

    private func progressText(_ package: ModelPackage, received: Int64) -> String {
        var parts = [l10n.format("models.received", table: .settings, size(received), size(package.bytes))]
        let live = package.artifacts.compactMap { state.downloadProgress[$0.id] }.first {
            $0.received < ($0.total ?? 0)
        }
        if let live, live.bytesPerSecond > 0 {
            parts.append(l10n.format("models.speed", table: .settings, live.bytesPerSecond / 1_000_000))
            let left = Double(package.bytes - received) / live.bytesPerSecond
            parts.append(left < 60
                ? l10n.string("models.lessThanMinute", table: .settings)
                : l10n.format("models.minutes", table: .settings, Int((left / 60).rounded(.up))))
        }
        return parts.joined(separator: l10n.string("separator", table: .settings))
    }

    private func needsTerms(_ package: ModelPackage) -> Bool { package.kind == .language }

    private func isFailed(_ status: ModelPackageStatus) -> Bool {
        if case .failed = status { return true }
        return false
    }

    private func title(_ package: ModelPackage) -> String {
        let key = switch package.kind {
        case .language: "models.gemma"
        case .voice: "models.parakeet"
        case .tts: "models.kokoro"
        }
        return l10n.string(key, table: .settings)
    }

    private func size(_ bytes: Int64) -> String {
        bytes >= 1_000_000_000
            ? l10n.format("models.gb", table: .settings, Double(bytes) / 1_000_000_000)
            : l10n.format("models.mb", table: .settings, Double(bytes) / 1_000_000)
    }
}
