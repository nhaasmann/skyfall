import SkyfallOnboarding
import SkyfallTheme
import SwiftUI

// ---------------------------------------------------------------------------
// The controls of the Settings window: groups with a hairline around them,
// rows with a title and a detail, the wide switch and the menu capsule.
// ---------------------------------------------------------------------------

enum MonoMetrics {
    /// From the window's edge to a group.
    static let margin: CGFloat = 18
    /// From a group's edge to its rows.
    static let inset: CGFloat = 16
    static let rowPadding: CGFloat = 10.5
    static let detailFont = Font.system(size: 12)
    static let menuWidth: CGFloat = 216
}

// MARK: - Groups

/// `.formStyle(.grouped)` fills its groups; these are outlines on the surface.
struct MonoFormStyle: FormStyle {
    func makeBody(configuration: Configuration) -> some View {
        ScrollView {
            Group(sections: configuration.content) { sections in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(sections) { section in
                        MonoGroup(section: section, isFirst: section.id == sections.first?.id)
                    }
                }
            }
            .padding(.horizontal, MonoMetrics.margin)
            .padding(.vertical, MonoMetrics.margin)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollContentBackground(.hidden)
        // Rows fade out under what is above the form. At rest the fade lies in
        // the empty margin.
        .overlay(alignment: .top) {
            LinearGradient(colors: [Mono.surface, Mono.surface.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: MonoMetrics.margin - 2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .labeledContentStyle(MonoRowStyle())
        .toggleStyle(MonoSwitchStyle())
        .buttonStyle(MonoPushStyle())
        // For native pop-up buttons, which take no button style.
        .buttonBorderShape(.capsule)
        .menuStyle(MonoMenuStyle())
        .progressViewStyle(MonoProgressStyle())
        .font(.system(size: 13))
    }
}

private struct MonoGroup: View {
    let section: SectionConfiguration
    let isFirst: Bool

    /// A group without a header stays closer to the one above; small print
    /// alone does not belong to it.
    private var gap: CGFloat {
        isFirst ? 0 : section.header.isEmpty && !section.content.isEmpty ? MonoMetrics.margin : 25
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !section.header.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(section.header) { line in
                        let isTitle = line.id == section.header.first?.id
                        line
                            .font(isTitle ? .system(size: 13, weight: .medium) : MonoMetrics.detailFont)
                            .accessibilityAddTraits(isTitle ? .isHeader : [])
                    }
                }
                .foregroundStyle(Mono.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, MonoMetrics.inset)
            }
            if !section.content.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(section.content) { row in
                        if row.id != section.content.first?.id {
                            Rectangle().fill(Mono.divider).frame(height: 1).accessibilityHidden(true)
                        }
                        row
                            .padding(.vertical, MonoMetrics.rowPadding)
                            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                    }
                }
                .padding(.horizontal, MonoMetrics.inset)
                .monoHairline(cornerRadius: Mono.groupRadius)
            }
            if !section.footer.isEmpty {
                VStack(alignment: .leading, spacing: 4) { ForEach(section.footer) { $0 } }
                    .padding(.horizontal, MonoMetrics.inset)
            }
        }
        .padding(.top, gap)
    }
}

// MARK: - Rows

/// A title, smaller grey lines under it, and the control at the right.
struct MonoRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        MonoRow { configuration.label } control: { configuration.content }
    }
}

private struct MonoRow<Title: View, Control: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    @ViewBuilder let title: Title
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Group(subviews: title) { lines in
                    if let first = lines.first { first }
                    ForEach(lines.dropFirst()) { line in
                        line.font(MonoMetrics.detailFont).foregroundStyle(Mono.secondary)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .opacity(isEnabled ? 1 : 0.45)
            Spacer(minLength: 20)
            HStack(spacing: 8) { control }
        }
    }
}

/// A value nobody can change here.
struct MonoValueRow: View {
    let title: String
    let value: String

    var body: some View {
        LabeledContent(title) { Text(value).foregroundStyle(Mono.secondary) }
    }
}

/// An option of a radio group that looks like a row of its own. The native
/// group keeps its arrow keys, and takes no lines between its options.
struct MonoRadioLabel: View {
    let title: String
    let isFirst: Bool

    var body: some View {
        Text(title)
            .padding(.vertical, 8)
            .overlay(alignment: .topLeading) {
                if !isFirst {
                    Rectangle().fill(Mono.divider)
                        .frame(width: SettingsTab.width - 2 * (MonoMetrics.margin + MonoMetrics.inset), height: 1)
                        // In the middle of the space between two options.
                        .offset(y: -3.5)
                        .accessibilityHidden(true)
                }
            }
    }
}

// MARK: - Switch

/// The wide switch. Pressed, focused and read aloud like the native one.
struct MonoSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        MonoRow {
            configuration.label.accessibilityHidden(true)
        } control: {
            MonoSwitch(isOn: configuration.$isOn)
                .accessibilityRepresentation {
                    Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
                }
        }
    }
}

private struct MonoSwitch: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            Capsule()
                .fill(isOn ? Mono.track : Mono.track.opacity(0.7))
                .frame(width: 54, height: 25)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Capsule().fill(Mono.accent).frame(width: 34, height: 21).padding(2)
                }
        }
        .buttonStyle(SwitchButton())
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: isOn)
    }

    private struct SwitchButton: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration) }

        private struct Look: View {
            @Environment(\.isEnabled) private var isEnabled
            @Environment(\.colorSchemeContrast) private var contrast
            let configuration: Configuration

            var body: some View {
                configuration.label
                    .overlay { if contrast == .increased { Capsule().strokeBorder(Mono.secondary) } }
                    .brightness(configuration.isPressed ? -0.08 : 0)
                    .opacity(isEnabled ? 1 : 0.4)
                    .contentShape(Capsule())
                    .contentShape(.focusEffect, Capsule())
            }
        }
    }
}

// MARK: - Menus

/// A menu as a capsule with two chevrons.
struct MonoMenuStyle: MenuStyle {
    func makeBody(configuration: Configuration) -> some View {
        Menu(configuration)
            .menuStyle(.button)
            .buttonStyle(Capsuled())
            .menuIndicator(.hidden)
    }

    private struct Capsuled: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration) }

        private struct Look: View {
            @Environment(\.isEnabled) private var isEnabled
            let configuration: Configuration

            var body: some View {
                HStack(spacing: 10) {
                    configuration.label.lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .font(.system(size: 13))
                .foregroundStyle(Mono.primary)
                .padding(.leading, 12)
                .padding(.trailing, 10)
                .frame(height: 25)
                .background(Capsule().fill(Mono.control))
                .brightness(configuration.isPressed ? 0.08 : 0)
                .opacity(isEnabled ? 1 : 0.4)
                .contentShape(Capsule())
                .contentShape(.focusEffect, Capsule())
            }
        }
    }
}

/// One choice of a `MonoMenuPicker`.
struct MonoMenuOption<Value: Hashable>: Identifiable {
    let title: String
    let value: Value
    var id: Value { value }

    init(_ title: String, _ value: Value) {
        self.title = title
        self.value = value
    }
}

/// `Picker` with `.pickerStyle(.menu)`, whose button cannot be restyled.
struct MonoMenuPicker<Value: Hashable>: View {
    let title: String
    let detail: String?
    @Binding var selection: Value
    /// With a line between two groups.
    let groups: [[MonoMenuOption<Value>]]

    init(_ title: String, detail: String? = nil, selection: Binding<Value>, groups: [[MonoMenuOption<Value>]]) {
        self.title = title
        self.detail = detail
        _selection = selection
        self.groups = groups.filter { !$0.isEmpty }
    }

    init(_ title: String, detail: String? = nil, selection: Binding<Value>, options: [MonoMenuOption<Value>]) {
        self.init(title, detail: detail, selection: selection, groups: [options])
    }

    private var current: String {
        groups.joined().first { $0.value == selection }?.title ?? ""
    }

    var body: some View {
        LabeledContent {
            Menu {
                Picker(title, selection: $selection) {
                    ForEach(groups.indices, id: \.self) { index in
                        if index > 0 { Divider() }
                        ForEach(groups[index]) { Text($0.title).tag($0.value) }
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Text(current).frame(maxWidth: .infinity, alignment: .leading)
            }
            .menuStyle(MonoMenuStyle())
            .frame(width: MonoMetrics.menuWidth)
            .accessibilityLabel(title)
            .accessibilityValue(current)
        } label: {
            Text(title)
            if let detail { Text(detail) }
        }
    }
}

// MARK: - Symbols

/// The small picture at the start of a row.
struct MonoSymbolTile: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Mono.accent)
            .frame(width: 27, height: 27)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Mono.control.opacity(0.75)))
            .accessibilityHidden(true)
    }
}
