import AppKit
import Foundation
import SkyfallCore
import SkyfallL10n
import SkyfallSession
import Testing
@testable import SkyfallApp

@Suite
struct LocalizationTests {
    /// Use the source files. A compiled property list has already lost duplicate keys.
    private func read(_ url: URL) throws -> [String: String] {
        let source = try String(contentsOf: url, encoding: .utf8)
        let plist = try PropertyListSerialization.propertyList(from: Data(source.utf8), format: nil)
        let entries = try #require(plist as? [String: String])
        let assignments = source.matches(of: #/"(?:\\.|[^"\\])*"\s*=\s*"(?:\\.|[^"\\])*"\s*;/#)
        #expect(!entries.isEmpty, "\(url.lastPathComponent)")
        #expect(assignments.count == entries.count, "Duplicate or malformed assignment in \(url.path)")
        for (key, value) in entries {
            #expect(!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(url.path) \(key)")
        }
        return entries
    }

    /// Compare by argument position, so translations may reorder the arguments.
    /// Include flags, padding, precision and length. %% consumes no argument.
    private func specifiers(_ text: String) -> [String] {
        let pattern = #/%(?:%|(?:[1-9]\d*\$)?[-+ #0']*\d*(?:\.\d+)?(?:hh|ll|[hljztLq])?[@diuoxXfFeEgGaAcCsSp])/#
        var next = 1
        var result: [String] = []
        for match in text.matches(of: pattern) {
            let token = match.output
            if token == "%%" || token.contains("$") {
                result.append(String(token))
            } else {
                result.append("%\(next)$\(token.dropFirst())")
                next += 1
            }
        }
        return result.sorted()
    }

    @Test func formatPositionsAndTypes() {
        let expected = specifiers("%@ %d %lld %.1f%%")
        #expect(expected == specifiers("%4$.1f%% %2$d %3$lld %1$@"))
        #expect(expected != specifiers("%@ %lld %d %.1f%%"))
        #expect(expected != specifiers("%1$@ %2$d %2$lld %4$.1f%%"))
        #expect(expected != specifiers("%@ %d %lld %.2f%%"))
    }

    @Test func sourceTablesAreCompleteAndMatchTheBundle() throws {
        let swift = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let resources = swift.appendingPathComponent("Sources/SkyfallL10n/Resources")
        let info = swift.deletingLastPathComponent().appendingPathComponent("config/Localization")

        let bundled = UILanguage.available
        #expect(bundled.first == .english)
        #expect(bundled.contains(.simplifiedChinese))

        func check(_ root: URL, _ name: String, table: L10nTable? = nil) throws {
            let lprojDirs = try FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: nil
            ).filter { $0.pathExtension == "lproj" }
            let languages = lprojDirs.map { UILanguage(rawValue: $0.deletingPathExtension().lastPathComponent) }
            #expect(Set(languages) == Set(bundled), "\(name) localizations should match bundled languages")

            func entries(_ l10n: L10n) throws -> [String: String] {
                let url = root.appendingPathComponent("\(l10n.language.rawValue).lproj/\(name).strings")
                let values = try read(url)
                if let table {
                    for (key, value) in values {
                        #expect(l10n.string(key, table: table) == value, "\(url.path) \(key)")
                    }
                }
                return values
            }
            let en = try entries(.english)
            for language in bundled where language != .english {
                let translatedEntries = try entries(L10n(language: language))
                #expect(Set(en.keys) == Set(translatedEntries.keys), "\(name) (\(language.rawValue))")
                for (key, value) in en {
                    let translated = try #require(translatedEntries[key], "\(name) (\(language.rawValue)) \(key)")
                    #expect(specifiers(value) == specifiers(translated), "\(name) (\(language.rawValue)) \(key)")
                }
            }
        }

        #expect(L10nTable.allCases.count == 5)
        for table in L10nTable.allCases {
            try check(resources, table.rawValue, table: table)
        }
        try check(info, "InfoPlist")
    }

    @MainActor @Test(arguments: UILanguage.available.map(L10n.init))
    func settingsTabStripFits(_ l10n: L10n) throws {
        _ = NSApplication.shared
        let settings = SettingsController(l10n: l10n)
        settings.select(.general)
        let window = try #require(settings.sheetWindow)
        defer { window.close() }
        window.layoutIfNeeded()
        #expect(SettingsTab.allCases.count == 9)
        #expect(Set(SettingsTab.allCases.map(\.snapshotID)).count == 9)
        #expect(window.frame.width <= SettingsTab.width)
        #expect(settings.tabLabels.count >= SettingsTab.allCases.count)
        let strip = SettingsHeader.tabWidth * CGFloat(settings.tabLabels.count) + 2 * MonoMetrics.margin
        #expect(strip <= window.frame.width, "\(l10n.language) strip \(strip)")
        for tab in SettingsTab.allCases {
            let title = tab.title(l10n: l10n)
            #expect(settings.tabLabels.contains(title))
            #expect(settingsTabLabelFits(title), "\(l10n.language) \(title)")
        }
    }

    @MainActor @Test func missingVoiceWarningBelongsOnlyToTheMissingModels() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let health = VoiceHealth(l10n: .chinese)
        var snapshot = SessionSnapshot()
        let missing = SessionEvent.error("voice stack unavailable (sherpa-onnx dylib, Parakeet model or Silero VAD missing)")
        snapshot.apply(missing)
        health.process(missing, snapshot: &snapshot, modelsRoot: root)
        #expect(snapshot.isVoiceMissingError && snapshot.statusIsError)
        #expect(snapshot.statusText?.contains("尚未安装") == true)
        snapshot.apply(.state(.micMuted))
        VoiceHealth.clearMissing(&snapshot)
        #expect(snapshot.statusText == nil)
        #expect(!snapshot.isVoiceMissingError && !snapshot.statusIsError)

        snapshot.apply(missing)
        health.process(missing, snapshot: &snapshot, modelsRoot: root)
        let unrelated = SessionEvent.error("Voice off: something else")
        snapshot.apply(unrelated)
        health.process(unrelated, snapshot: &snapshot, modelsRoot: root)
        VoiceHealth.clearMissing(&snapshot)
        #expect(!snapshot.isVoiceMissingError && snapshot.statusIsError)
        #expect(snapshot.statusText == "Voice off: something else")
    }

    @Test func actionFinishesBeforeResponseButAQuestionStaysOpen() {
        var snapshot = SessionSnapshot()
        snapshot.apply(.requestStarted(id: "first", text: "Open Mail"))
        snapshot.apply(.statusText("Done"))
        #expect(snapshot.isActionDone && snapshot.response == nil)
        #expect(SessionDisplay(.chinese).status(snapshot) == "已完成")
        #expect(snapshot.statusText == "Done")
        snapshot.apply(.responseDone(.completed))
        #expect(snapshot.isActionDone)

        let question = "Did you mean Pay 50%? Reply yes or no."
        snapshot.apply(.requestStarted(id: "second", text: "Pay"))
        #expect(!snapshot.isActionDone)
        snapshot.apply(.proposedAction(ProposedAction(
            action: .ask(question: question), p: nil, stage: .model, needsConfirmation: false
        )))
        snapshot.apply(.statusText(question))
        snapshot.apply(.responseDone(.completed))
        #expect(!snapshot.isActionDone && snapshot.isActive())
        #expect(snapshot.statusText == question && snapshot.proposedAction?.question == question)
        #expect(isYesNoQuestion(question))
        #expect(SessionDisplay(.chinese).status(snapshot) == "你指的是“Pay 50%”吗？请回答是或否。")

        snapshot.apply(.statusText("Done"))
        snapshot.apply(.error("Done"))
        #expect(!snapshot.isActionDone && snapshot.statusIsError)
        #expect(SessionDisplay(.chinese).status(snapshot) == "Done")
        snapshot.apply(.statusText("Done"))
        snapshot.apply(.state(.listening))
        #expect(!snapshot.isActionDone && snapshot.statusText == nil)
    }

    @Test func localizedDisplayPreservesPayloads() {
        let display = SessionDisplay(.chinese)
        var snapshot = SessionSnapshot()
        snapshot.apply(.statusText("Proposed: type \"50% %@\""))
        #expect(display.status(snapshot) == "建议输入“50% %@”")
        #expect(display.step("Find target") == "查找目标")
        #expect(display.stage("vision") == "视觉")
        #expect(display.reason("Another app covers the place to scroll. Move its window aside, then ask again.")
            == "“另一个 App”挡住了要滚动的位置。请移开窗口，再重新发出请求。")
        #expect(display.question("Which app did you mean?") == "Which app did you mean?")
        snapshot.apply(.error("An unknown error"))
        #expect(display.status(snapshot) == "An unknown error")
        let action = ProposedAction(kind: .type, p: nil, needsConfirmation: false, stage: .rule, text: "private")
        #expect(!display.spokenConfirmation(action).contains("private"))
    }

    /// A phrase reworded in the session would quietly stay English in every other language.
    @Test func matchedPhrasesAreStillWhatTheSessionSays() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        // Only the snapshots and the demo in SkyfallApp say these.
        let demoOnly: Set = ["status.capture", "status.review", "status.understand"]
        let own = ["SkyfallCore", "SkyfallSession"].map { sources.appendingPathComponent($0) }
        var said = ""
        for directory in own {
            let files = try #require(FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" {
                let source = try String(contentsOf: file, encoding: .utf8)
                said += templates(source.split(separator: "\n").filter { $0.contains("\"") }.joined(separator: "\n"))
            }
        }
        // Put together from parts: what has to be there instead of the whole.
        let parts: [String: [String]] = [
            "live.choose": ["\"Choosing\""],
            "live.down": ["Scrolling %@…"], "live.up": ["Scrolling %@…"],
            "proposal.down": ["Proposed: scroll %@"], "proposal.up": ["Proposed: scroll %@"],
            "status.undoTyping": ["label = \"Undo typing\"", "\"%@ — %@\""],
            "status.reopen": ["label = \"Reopen tab\"", "\"%@ — %@\""],
            "status.putBack": ["label = \"Put Back\"", "\"%@ — %@\""],
            "reason.cover": ["%@ covers the place to %@. Move its window aside, then ask again.", "to verb: String = \"click\""],
            "reason.coverScroll": ["%@ covers the place to %@. Move its window aside, then ask again.", "to: \"scroll\""],
            "reason.line": ["a line starts on %@: keep away from it", "\"“%@”\""],
            "reason.lineOther": ["a line starts on %@: keep away from it", "\"another control\""],
            "question.twins": ["There are %@ ", "controls called “", "Say the name next to the one you mean."],
            "reason.noApps": ["The person has not given this agent that app (Skyfall, Settings › Agents). It may use ", "\"no apps.\""],
            "reason.limited": ["The person has not given this agent that app (Skyfall, Settings › Agents). It may use ", "\"only: %@.\""],
        ]
        for key in SessionDisplay.matchedKeys.subtracting(demoOnly).sorted() {
            let phrase = L10n.english.string(key, table: .session)
            for part in parts[key] ?? [phrase] {
                #expect(said.contains(part), "\(key): the session no longer says \(part)")
            }
        }
    }

    /// Swift source with each interpolation as %@, escapes resolved and
    /// literals joined that are only split over lines.
    private func templates(_ source: String) -> String {
        var result = ""
        var rest = source[...]
        while let start = rest.range(of: "\\(") {
            result += rest[..<start.lowerBound] + "%@"
            var depth = 1
            var index = start.upperBound
            while index < rest.endIndex, depth > 0 {
                if rest[index] == "(" { depth += 1 } else if rest[index] == ")" { depth -= 1 }
                index = rest.index(after: index)
            }
            rest = rest[index...]
        }
        result += rest
        return result
            .replacing(#/"\s*\+\s*"/#, with: "")
            .replacing(#/\\u\{([0-9A-Fa-f]+)\}/#) { match in
                UInt32(match.output.1, radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ""
            }
            .replacing("\\\"", with: "\"")
    }

    @MainActor @Test func repliesAreSpokenInEnglish() {
        #expect(AppDelegate.spokenDisplay.l10n == .english)
        let action = ProposedAction(kind: .open, p: nil, needsConfirmation: false, stage: .rule, app: "Safari")
        #expect(AppDelegate.spokenDisplay.spokenConfirmation(action) == "Done — opened Safari")
    }

    @Test func languagePrecedenceAndScript() {
        #expect(L10n.resolved(
            override: .english, preference: .simplifiedChinese, preferredLocalizations: ["zh-Hans"]
        ) == .english)
        #expect(L10n.resolved(
            override: .simplifiedChinese, preference: .english, preferredLocalizations: ["en"]
        ) == .chinese)
        #expect(L10n.resolved(preference: .english, preferredLocalizations: ["zh-Hans"]) == .english)
        #expect(L10n.resolved(preference: .simplifiedChinese, preferredLocalizations: ["en"]) == .chinese)
        #expect(L10n.resolved(preference: .system, preferredLocalizations: ["fr", "zh-Hans-CN"]) == .chinese)
        #expect(L10n.resolved(preference: .system, preferredLocalizations: ["en", "zh-Hans"]) == .english)
        #expect(L10n.resolved(preference: .system, preferredLocalizations: ["zh-Hant", "zh-TW"]) == .english)
        #expect(L10n.resolved(preference: .system, preferredLocalizations: []) == .english)

        // Adding another localization works without changing Swift enums.
        let ja = UILanguage(rawValue: "ja")
        let zhHant = UILanguage(rawValue: "zh-Hant")
        let extended = [UILanguage.english, .simplifiedChinese, ja, zhHant]
        #expect(L10n.resolved(preference: .system, preferredLocalizations: ["ja-JP"], available: extended).language == ja)
        #expect(L10n.resolved(preference: .system, preferredLocalizations: ["zh-TW"], available: extended).language == zhHant)
        #expect(L10n.resolved(preference: .language(ja), preferredLocalizations: ["en"], available: extended).language == ja)
        #expect(!UILanguage.english.nativeName.isEmpty)
        #expect(!UILanguage.simplifiedChinese.nativeName.isEmpty)
        #expect(!ja.nativeName.isEmpty)
    }
}
