import AppKit
import SwiftUI

// ---------------------------------------------------------------------------
// Mono — the monochrome look: near-black surfaces, hairline edges, white for
// what matters. The only color left is red, for errors and for "may act in
// every app": both are warnings and must not depend on a shade of gray.
// ---------------------------------------------------------------------------

public enum Mono {
    // MARK: Surfaces, from the back to the front

    /// Panels and windows.
    public static let surface = Color(white: 0.105)
    /// A well inside a surface: cards that are not chosen, a sample window.
    public static let well = Color(white: 0.07)
    /// Something lying on a surface: chips, strips, round buttons.
    public static let raised = Color(white: 0.172)
    /// What is chosen in a row of choices.
    public static let selected = Color(white: 0.20)
    /// A secondary button on something raised, a menu button.
    public static let control = Color(white: 0.30)
    /// The empty part of a progress line, a switch's track.
    public static let track = Color(white: 0.23)

    // MARK: Lines and text

    public static let hairline = Color.white.opacity(0.15)
    public static let divider = Color.white.opacity(0.10)
    public static let primary = Color(white: 0.96)
    public static let secondary = Color(white: 0.68)
    /// Prominent fills: the main button, finished progress. Text on it is `onAccent`.
    public static let accent = Color.white
    public static let onAccent = Color.black
    public static let warning = Color(red: 1, green: 0.42, blue: 0.40)

    // MARK: AppKit, for views that draw themselves

    public static let nsAccent = NSColor.white
    public static let nsOnAccent = NSColor.black
    public static let nsControl = NSColor(white: 0.30, alpha: 1)
    public static let nsPrimary = NSColor(white: 0.96, alpha: 1)

    // MARK: Shape

    public static let panelRadius: CGFloat = 24
    public static let groupRadius: CGFloat = 18
    public static let stripRadius: CGFloat = 16
    public static let controlRadius: CGFloat = 13
}

extension View {
    /// A hairline around a rounded surface.
    public func monoHairline(cornerRadius: CGFloat, width: CGFloat = 1) -> some View {
        overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Mono.hairline, lineWidth: width)
        }
    }
}
