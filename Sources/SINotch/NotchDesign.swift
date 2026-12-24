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
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let large = size == .large || controlSize == .large
        let ink = scheme == .dark ? Color.white : .black
        let surface = scheme == .dark ? Color.black : .white
        let foreground = configuration.role == .destructive ? Color.red : ink
        let secondary = contrast == .increased ? 0.27 : hovering && enabled ? 0.19 : 0.115
        return configuration.label
            .font(.system(size: large ? 12.5 : 12, weight: prominent ? .semibold : .medium))
            .padding(.horizontal, large ? 14 : 11)
            .frame(minHeight: large ? 30 : 25)
            .foregroundStyle(prominent && enabled ? surface : foreground.opacity(enabled ? 0.94 : 0.4))
            .background {
                Capsule().fill(prominent && enabled ? ink.opacity(hovering ? 1 : 0.93) : ink.opacity(secondary))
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
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let ink = scheme == .dark ? Color.white : .black
        return configuration.label
            .foregroundStyle(ink.opacity(selected || hovering ? 1 : 0.72))
            .background {
                if selected {
                    Capsule().fill(ink.opacity(contrast == .increased ? 0.32 : navigation ? 0.15 : 0.115))
                } else if hovering {
                    Capsule().fill(ink.opacity(0.07))
                }
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
    }
}

/// Settings use the same selectable pills as the island navigation.
struct NotchSegments<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let choices: [(Value, String)]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(choices, id: \.0) { value, label in
                Button { selection = value } label: {
                    Text(label).font(.system(size: 12, weight: selection == value ? .semibold : .medium))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(NotchSegmentStyle(selected: selection == value, navigation: true))
                .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
        .padding(3).background(Color.primary.opacity(0.05), in: Capsule())
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}
