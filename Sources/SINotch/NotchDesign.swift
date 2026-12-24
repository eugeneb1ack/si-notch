import SwiftUI
import AppKit

typealias NotchDesign = NotchPalette

extension NotchPalette {
    // Keep the camera black. Only controls and content get raised surfaces.
    static let card = Color(red: 0.078, green: 0.081, blue: 0.094)
    static let surface = Color(red: 0.116, green: 0.122, blue: 0.142)
    static let divider = Color.white.opacity(0.105)
    static let selected = Color.white.opacity(0.13)
    static let control = Color(nsColor: .controlAccentColor)
}

struct BrandMark: View {
    var size: CGFloat = 24
    var body: some View {
        Image(nsImage: NSApplication.shared.applicationIconImage)
            .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            .frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct NotchActionButtonStyle: ButtonStyle {
    var prominent = false
    var size: ControlSize = .regular
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let large = size == .large
        let secondary = contrast == .increased ? 0.27 : hovering && enabled ? 0.19 : 0.115
        return configuration.label
            .font(.system(size: large ? 12.5 : 12, weight: prominent ? .semibold : .medium))
            .padding(.horizontal, large ? 14 : 11)
            .frame(minHeight: large ? 30 : 25)
            .foregroundStyle(prominent && enabled ? Color.black : Color.white.opacity(enabled ? 0.94 : 0.4))
            .background {
                Capsule().fill(prominent && enabled ? Color(white: hovering ? 1 : 0.93) : .white.opacity(secondary))
            }
            .contentShape(Capsule())
            .onHover { hovering = $0 }
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
    }
}

struct NotchSegmentStyle: ButtonStyle {
    let selected: Bool
    var navigation = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(selected || hovering ? .white : NotchDesign.secondary)
            .background {
                if selected {
                    Capsule().fill(.white.opacity(contrast == .increased ? 0.32 : navigation ? 0.15 : 0.115))
                } else if hovering {
                    Capsule().fill(.white.opacity(0.07))
                }
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
    }
}
