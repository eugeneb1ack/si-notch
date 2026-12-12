import SwiftUI

/// Older saved translucent choices migrate to a solid black camera surface.
/// Only controls use glass. The island itself stays opaque.
enum IslandAppearance: String, CaseIterable, Identifiable {
    case opaque
    var id: String { rawValue }
    var label: String { L10n.tr("appearance.opaque") }
    static func resolve(_ rawValue: String) -> IslandAppearance { .opaque }
    func effective(reduceTransparency: Bool) -> IslandAppearance { .opaque }
}

struct IslandAppearanceSurface: View {
    var body: some View { Color.black }
}

/// Native glass buttons keep system interaction, keyboard and accessibility behavior.
/// Older systems and Reduce Transparency use the native bordered button styles.
struct IslandGlassButtonStyle: PrimitiveButtonStyle {
    var prominent = false
    var destructive = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if #available(macOS 26.0, *), !reduceTransparency, contrast != .increased {
            // Use the same native capsule for both actions. On macOS the
            // prominent bezel can override the requested shape.
            Button(configuration).buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .foregroundStyle(destructive ? Color(red: 1, green: 0.68, blue: 0.66) : .white)
                .background {
                    if prominent && enabled { Capsule().fill(NotchDesign.control.opacity(0.9)) }
                }
        } else if prominent {
            Button(configuration).buttonStyle(.borderedProminent)
                .tint(NotchDesign.control)
        } else {
            Button(configuration).buttonStyle(.bordered)
                .foregroundStyle(destructive ? Color(red: 1, green: 0.68, blue: 0.66) : .white.opacity(0.9))
        }
    }
}
