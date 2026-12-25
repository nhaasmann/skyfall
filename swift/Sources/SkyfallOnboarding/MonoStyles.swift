import SkyfallTheme
import SwiftUI

// ---------------------------------------------------------------------------
// The monochrome controls that setup and the Settings window share.
// ---------------------------------------------------------------------------

/// A button in one of the three weights of the design.
public struct MonoPushStyle: ButtonStyle {
    public enum Kind: Sendable {
        /// White with black text: the one main action.
        case main
        /// `control`, for everything else that has a shape.
        case secondary
    }

    private let kind: Kind
    /// Tall buttons stand on their own at the bottom of a window; the others
    /// sit in a row.
    private let isTall: Bool

    public init(_ kind: Kind = .secondary, isTall: Bool = false) {
        self.kind = kind
        self.isTall = isTall
    }

    public func makeBody(configuration: Configuration) -> some View {
        Push(configuration: configuration, kind: kind, isTall: isTall)
    }

    private struct Push: View {
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlSize) private var controlSize
        let configuration: Configuration
        let kind: Kind
        let isTall: Bool

        private var isSmall: Bool { controlSize == .small || controlSize == .mini }
        /// Black on a dimmed white cannot be read: without its action the main
        /// button looks like the others.
        private var isWhite: Bool { kind == .main && isEnabled }
        private var height: CGFloat { isTall ? 34 : isSmall ? 22 : 25 }

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: isTall ? Mono.controlRadius : height / 2, style: .continuous)
            configuration.label
                .font(.system(size: isSmall ? 12 : 13, weight: isTall ? .semibold : .regular))
                .foregroundStyle(isWhite ? Mono.onAccent : Mono.primary)
                .lineLimit(1)
                .padding(.horizontal, isTall ? 16 : 12)
                .frame(minHeight: height)
                .background(shape.fill(isWhite ? Mono.accent : Mono.control))
                .brightness(configuration.isPressed ? (isWhite ? -0.2 : 0.08) : 0)
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(shape)
                .contentShape(.focusEffect, shape)
        }
    }
}

/// A thin white line on `track`; a spinner while nobody knows how long.
public struct MonoProgressStyle: ProgressViewStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        if let fraction = configuration.fractionCompleted {
            Capsule()
                .fill(Mono.track)
                .overlay(alignment: .leading) {
                    GeometryReader { geometry in
                        Capsule()
                            .fill(Mono.accent)
                            .frame(width: max(4, geometry.size.width * min(max(fraction, 0), 1)))
                            .opacity(fraction > 0 ? 1 : 0)
                    }
                }
                .frame(height: 4)
                .accessibilityRepresentation {
                    ProgressView(value: fraction) { configuration.label }.progressViewStyle(.linear)
                }
        } else {
            ProgressView(configuration).progressViewStyle(.circular)
        }
    }
}

/// The look of a card in a row of choices: the chosen one is outlined in
/// white, the others lie in a well.
public struct MonoCardStyle: ButtonStyle {
    private let isSelected: Bool
    private let cornerRadius: CGFloat

    public init(isSelected: Bool, cornerRadius: CGFloat = 14) {
        self.isSelected = isSelected
        self.cornerRadius = cornerRadius
    }

    public func makeBody(configuration: Configuration) -> some View {
        Card(configuration: configuration, isSelected: isSelected, cornerRadius: cornerRadius)
    }

    private struct Card: View {
        @Environment(\.isEnabled) private var isEnabled
        let configuration: Configuration
        let isSelected: Bool
        let cornerRadius: CGFloat

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            configuration.label
                .background(shape.fill(isSelected ? Mono.selected : Mono.well))
                .overlay { if isSelected { shape.strokeBorder(Mono.accent, lineWidth: 1.5) } }
                .brightness(configuration.isPressed ? 0.05 : 0)
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(shape)
                .contentShape(.focusEffect, shape)
        }
    }
}

extension View {
    /// The content of a window or sheet in the monochrome look: always dark,
    /// with native controls tinted white.
    public func monoWindowContent() -> some View {
        foregroundStyle(Mono.primary)
            .symbolRenderingMode(.monochrome)
            .tint(Mono.accent)
            .background(Mono.surface)
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
    }
}
