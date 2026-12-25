import AppKit
import SkyfallCore
import SkyfallL10n
import SkyfallOnboarding
import SkyfallSession
import SkyfallTheme
import SwiftUI

// ---------------------------------------------------------------------------
// Coding agents: the server that listens for them while they are allowed, and
// Settings › Agents.
// ---------------------------------------------------------------------------

/// Something an agent asked for lately.
struct AgentActivity: Identifiable, Equatable {
    enum State { case running, done, failed }

    let id = UUID()
    var client: String
    var what: String
    var at = Date()
    var state = State.running
}

/// An agent that has Skyfall among its tools and runs now.
struct ConnectedAgent: Identifiable, Equatable {
    let id = UUID()
    var client: String
    var folder: String?
    /// What its calls carry; nil when it sent none.
    var session: String?
    var requests = 0
    var lastRequest: Date?

    var use: String { use(l10n: .english) }

    func use(l10n: L10n) -> String {
        guard let lastRequest else { return l10n.string("agents.unused", table: .settings) }
        let time = lastRequest.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: l10n.locale))
        return l10n.format(
            requests == 1 ? "agents.request" : "agents.requests", table: .settings, requests, time
        )
    }
}

@MainActor
final class AgentsModel: ObservableObject {
    static let kept = 8
    var l10n: L10n
    let connector: AgentConnector

    init(l10n: L10n = .english, connector: AgentConnector? = nil) {
        self.l10n = l10n
        self.connector = connector ?? AgentConnector()
    }

    @Published var connected: [ConnectedAgent] = []

    @Published var activity: [AgentActivity] = []
    /// The socket could not be made: agents are on and cannot connect.
    @Published var failed = false
    private var server: AgentServer?

    var working: AgentActivity? { activity.first { $0.state == .running } }

    /// Who is there, in a few words; nil when nobody is.
    var presence: String? { presence(l10n: l10n) }

    func presence(l10n: L10n) -> String? {
        switch connected.count {
        case 0: nil
        case 1: l10n.format("agents.connected", table: .settings, connected[0].client)
        default: l10n.format("agents.connectedCount", table: .settings, connected.count)
        }
    }

    /// Listen, or stop listening and end what runs for an agent.
    func apply(_ settings: AgentSettings, answer: @escaping @MainActor (AgentCall) async -> AgentReply) {
        guard settings.isOn else {
            server?.stop()
            server = nil
            failed = false
            return
        }
        guard server == nil else { return }
        let new = AgentServer { [weak self, l10n] call in
            await self?.handle(call, answer: answer)
                ?? AgentReply(l10n.string("agents.closing", table: .settings), isError: true)
        }
        failed = !new.start()
        server = failed ? nil : new
    }

    /// Lists the agent until it hangs up, which ends `answer`.
    private func stay(_ call: AgentCall, answer: @MainActor (AgentCall) async -> AgentReply) async -> AgentReply {
        let agent = ConnectedAgent(
            client: AgentCall.shownName(call.client), folder: call.folder.flatMap(AgentCall.shown), session: call.session
        )
        connected.append(agent)
        let reply = await answer(call)
        connected.removeAll { $0.id == agent.id }
        return reply
    }

    func handle(
        _ call: AgentCall, answer: @MainActor (AgentCall) async -> AgentReply
    ) async -> AgentReply {
        if call.tool == .connect { return await stay(call, answer: answer) }
        if let session = call.session, let index = connected.firstIndex(where: { $0.session == session }) {
            connected[index].requests += 1
            connected[index].lastRequest = Date()
        }
        guard call.tool != .stop else { return await answer(call) }
        let entry = AgentActivity(client: call.client, what: words(for: call))
        activity = [entry] + activity.prefix(Self.kept - 1)
        let reply = await answer(call)
        if let index = activity.firstIndex(where: { $0.id == entry.id }) {
            activity[index].state = reply.isError ? .failed : .done
            if let what = reply.what { activity[index].what = what }
        }
        return reply
    }

    /// Until it is known what the control is called.
    private func words(for call: AgentCall) -> String {
        switch call.tool {
        case .look:
            l10n.format(
                "agents.read", table: .settings,
                call.app.map { String($0.prefix(40)) } ?? l10n.string("agents.screen", table: .settings)
            )
        case .click: l10n.string("action.click", table: .settings)
        case .type: l10n.string("agents.type", table: .settings)
        case .press: l10n.string("agents.press", table: .settings)
        case .scroll: l10n.string("agents.scroll", table: .settings)
        case .drag: l10n.string("action.draw", table: .settings)
        case .screenshot:
            l10n.format(
                "agents.screenshot", table: .settings,
                call.app.map { String($0.prefix(40)) } ?? l10n.string("agents.front", table: .settings)
            )
        case .open: l10n.format("agents.open", table: .settings, String((call.app ?? call.url ?? "").prefix(60)))
        case .stop, .connect: ""
        }
    }
}

/// What tells an agent about Skyfall: a command for Terminal, or JSON.
enum AgentSetup {
    case claudeCode, codex, other

    func text(executable: String) -> String {
        switch self {
        case .claudeCode, .codex:
            let quoted = "'" + executable.replacingOccurrences(of: "'", with: "'\\''") + "'"
            return (self == .codex ? "codex mcp add" : "claude mcp add --scope user") + " skyfall -- \(quoted) --mcp"
        case .other:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.withoutEscapingSlashes]
            let path = (try? encoder.encode(executable)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
            return """
                {
                  "mcpServers": {
                    "skyfall": { "command": \(path), "args": ["--mcp"] }
                  }
                }
                """
        }
    }
}

struct AgentsSections: View {
    @Environment(\.l10n) private var l10n
    @Binding var agents: AgentSettings
    @ObservedObject var model: AgentsModel

    var body: some View {
        Section {
            Toggle(isOn: $agents.isOn) {
                SettingsRowLabel(
                    symbol: "terminal.fill", title: l10n.string("agents.allow", table: .settings),
                    detail: l10n.string("agents.allow.detail", table: .settings)
                )
            }
            if agents.isOn, model.failed {
                SettingsFootnote(l10n.string("agents.failed", table: .settings), symbol: "exclamationmark.triangle.fill")
            }
        } footer: {
            if !agents.isOn {
                SettingsFootnote(
                    l10n.string("agents.off", table: .settings),
                    symbol: "lock.shield")
            }
        }
        if agents.isOn { settings }
    }

    @ViewBuilder private var settings: some View {
        AgentListSection(
            connector: model.connector, connected: model.connected, agents: $agents, working: model.working?.client)
        Section {
            HStack(spacing: 11) {
                ForEach(AgentSettings.Access.allCases, id: \.self, content: card)
            }
            // Both cards as tall as the taller one.
            .fixedSize(horizontal: false, vertical: true)
            if agents.access == .act {
                Toggle(isOn: $agents.asksForEachApp) {
                    Text(l10n.string("agents.ask", table: .settings))
                    Text(agents.asksForEachApp
                        ? l10n.string("agents.ask.detail", table: .settings)
                        : l10n.string("agents.ask.off", table: .settings))
                }
            }
            if agents.access == .act {
                Toggle(isOn: $agents.asksSecondOpinion) {
                    Text(l10n.string("agents.review", table: .settings))
                    Text(l10n.string("agents.review.detail", table: .settings))
                }
            }
            Toggle(isOn: $agents.takesPictures) {
                Text(l10n.string("agents.pictures", table: .settings))
                Text(l10n.string("agents.pictures.detail", table: .settings))
            }
        } header: {
            Text(l10n.string("agents.access", table: .settings))
        } footer: {
            SettingsFootnote(
                l10n.string("agents.note", table: .settings),
                symbol: "lock.shield"
            )
        }
        if !model.activity.isEmpty {
            Section(l10n.string("agents.recent", table: .settings)) {
                ForEach(model.activity) { AgentActivityRow(activity: $0) }
            }
        }
    }

    private func card(_ access: AgentSettings.Access) -> some View {
        let selected = agents.access == access
        let look = access == .look
        return Button {
            agents.access = access
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                AgentScene(acts: !look)
                    .frame(height: 58)
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.string(look ? "agents.look" : "agents.act", table: .settings))
                        .fontWeight(.semibold)
                    Text(look ? l10n.string("agents.look.detail", table: .settings)
                        : l10n.string("agents.act.detail", table: .settings))
                        .font(MonoMetrics.detailFont)
                        .foregroundStyle(Mono.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .buttonStyle(MonoCardStyle(isSelected: selected))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A small window an agent reads, or works in.
private struct AgentScene: View {
    let acts: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "terminal.fill")
                .font(.system(size: 19))
                .foregroundStyle(Mono.primary)
            Image(systemName: acts ? "arrow.left.arrow.right" : "arrow.left")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Mono.secondary)
            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(Mono.control).frame(width: 62, height: 4)
                Capsule().fill(Mono.control).frame(width: 46, height: 4)
                RoundedRectangle(cornerRadius: 4)
                    .fill(acts ? Mono.accent : Mono.control)
                    .frame(width: 34, height: 12)
                    .overlay(alignment: .bottomTrailing) {
                        if acts {
                            Image(systemName: "cursorarrow").font(.system(size: 12, weight: .semibold))
                                .offset(x: 6, y: 7)
                        }
                    }
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Mono.surface))
            .monoHairline(cornerRadius: 7)
        }
        .accessibilityHidden(true)
    }
}

private struct AgentActivityRow: View {
    @Environment(\.l10n) private var l10n
    let activity: AgentActivity

    var body: some View {
        HStack(spacing: 10) {
            switch activity.state {
            case .running: ProgressView().controlSize(.small).frame(width: 16)
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Mono.primary).frame(width: 16)
            case .failed: Image(systemName: "minus.circle.fill").foregroundStyle(Mono.warning).frame(width: 16)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(activity.what).lineLimit(1)
                Text(activity.client).font(MonoMetrics.detailFont).foregroundStyle(Mono.secondary)
            }
            Spacer()
            Text(activity.at, style: .time).font(MonoMetrics.detailFont).foregroundStyle(Mono.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(stateDescription)
    }

    private var stateDescription: String {
        switch activity.state {
        case .running: l10n.string("agents.running", table: .settings)
        case .done: l10n.string("agents.done", table: .settings)
        case .failed: l10n.string("agents.unfinished", table: .settings)
        }
    }
}
