import SwiftUI
import AppKit

typealias NotchDesign = NotchPalette

extension NotchPalette {
    // Keep the camera black. Only controls and content get raised surfaces.
    static let surface = Color(red: 0.082, green: 0.084, blue: 0.095)
    static let divider = Color.white.opacity(0.095)
    static let selected = Color.white.opacity(0.105)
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
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .font(.system(size: 12, weight: .medium))
            .controlSize(.regular)
            .buttonStyle(IslandGlassButtonStyle(prominent: prominent, destructive: destructive))
    }
}
