import SwiftUI
import AppKit

typealias NotchDesign = NotchPalette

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
