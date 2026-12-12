import SwiftUI
import AppKit

typealias NotchDesign = NotchPalette

extension NotchPalette {
    // Keep the camera black. Only controls and content get raised surfaces.
    static let card = Color(red: 0.080, green: 0.080, blue: 0.088)
    static let surface = Color(red: 0.115, green: 0.115, blue: 0.125)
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

struct NotchActionButtonStyle: PrimitiveButtonStyle {
    var prominent = false
    var destructive = false
    var size: ControlSize = .regular
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .font(.system(size: 12, weight: .medium))
            .controlSize(size)
            .buttonStyle(IslandGlassButtonStyle(prominent: prominent, destructive: destructive))
            .buttonBorderShape(.capsule)
    }
}

struct NotchControlSurface: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        if #available(macOS 26.0, *), !reduceTransparency, contrast != .increased {
            Capsule().fill(.white.opacity(0.08)).glassEffect(.regular, in: Capsule())
        } else {
            Capsule().fill(contrast == .increased ? Color(white: 0.34) : Color(white: 0.20))
                .overlay(Capsule().strokeBorder(.white.opacity(contrast == .increased ? 0.55 : 0.16), lineWidth: 0.5))
        }
    }
}

/// The active segment and the filter share one shape and highlight. Only
/// the top-level navigation uses glass, keeping the content beneath it quiet.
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
                    if navigation {
                        NotchControlSurface()
                    } else {
                        Capsule().fill(contrast == .increased ? .white.opacity(0.26) : NotchDesign.selected)
                            .overlay(Capsule().strokeBorder(.white.opacity(contrast == .increased ? 0.55 : 0.09), lineWidth: 0.5))
                    }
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
