import AppKit
import SkyfallL10n
import Testing
@testable import SkyfallApp

/// Whether the strip shows this label whole, at the smallest size it may take.
@MainActor func settingsTabLabelFits(_ label: String) -> Bool {
    let font = NSFont.systemFont(ofSize: SettingsTabLabel.size * SettingsTabLabel.smallestScale, weight: .medium)
    let width = (label as NSString).size(withAttributes: [.font: font]).width
    return !label.isEmpty && width <= SettingsHeader.tabWidth - 2
}

@MainActor @Suite struct SettingsTabsTests {
    @Test("Every tab has its place in the strip, and the strip fits the window")
    func tabsFit() throws {
        _ = NSApplication.shared
        let settings = SettingsController()
        settings.select(.general)
        let window = try #require(settings.sheetWindow)
        defer { window.close() }
        window.layoutIfNeeded()
        #expect(settings.tabLabels.count == SettingsTab.allCases.count)
        let strip = SettingsHeader.tabWidth * CGFloat(settings.tabLabels.count)
        #expect(strip + 2 * MonoMetrics.margin <= window.frame.width, "strip \(strip)")
        #expect(settings.tabLabels.allSatisfy { settingsTabLabelFits($0) })
        #expect(!settingsTabLabelFits("Pointing and more"), "The check finds a label that is cut off")
    }

    @Test("Choosing a tab shows its pane at its size, with the title bar in place")
    func select() throws {
        _ = NSApplication.shared
        let settings = SettingsController()
        settings.select(.voice)
        let window = try #require(settings.sheetWindow)
        defer { window.close() }
        for tab in SettingsTab.allCases {
            let top = window.frame.maxY
            settings.select(tab)
            #expect(settings.selectedTab == tab)
            #expect(window.frame.maxY == top)
            #expect(window.frame.width == SettingsTab.width)
            #expect(window.frame.height <= tab.height)
            // 13 inches: 900 points, less the menu bar and the Dock.
            #expect(tab.height <= 780)
        }
    }

    @Test("The strip and the title follow the language")
    func language() throws {
        _ = NSApplication.shared
        let settings = SettingsController()
        settings.select(.privacy)
        let window = try #require(settings.sheetWindow)
        defer { window.close() }
        let polish = L10n(language: try #require(UILanguage.available.first { $0.rawValue == "pl" }))
        settings.l10n = polish
        #expect(settings.tabLabels == SettingsTab.allCases.map { $0.title(l10n: polish) })
        #expect(window.title == polish.string("window.settings", table: .settings))
        #expect(settings.selectedTab == .privacy)
    }

    @Test("Only complete corrections are saved, without stray spaces")
    func corrections() {
        let rows = [
            SpeechCorrection(heard: " get hub ", meant: "GitHub "), SpeechCorrection(heard: "half", meant: " "),
            SpeechCorrection(), SpeechCorrection(heard: "duck line", meant: "Dockline"),
        ]
        let words = SpeechCorrection.words(rows)
        #expect(words == ["get hub": "GitHub", "duck line": "Dockline"])
        #expect(SpeechCorrection.rows(words).map(\.heard) == ["duck line", "get hub"])
    }
}
