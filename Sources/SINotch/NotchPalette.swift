import SwiftUI

/// Shared by the island and the WidgetKit surface. Keep companion colours in
/// the original pixel renderer; do not tint flattened artwork to these values.
enum NotchPalette {
    static let accent = Color(red: 0.57, green: 0.90, blue: 0.79)
    static let ink = Color(red: 0.055, green: 0.067, blue: 0.065)
    static let secondary = Color.white.opacity(0.72)
    static let muted = Color.white.opacity(0.56)
    static let work = Color(red: 0.40, green: 0.89, blue: 0.56)
    static let attention = Color.orange
}
