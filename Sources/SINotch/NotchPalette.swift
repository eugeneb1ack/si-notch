import SwiftUI

/// Shared by the island, the pixel renderer and the WidgetKit surface.
enum NotchPalette {
    struct Tone {
        let red, green, blue: Double
        var color: Color { Color(red: red, green: green, blue: blue) }
    }

    static let running = Tone(red: 0.47, green: 0.84, blue: 0.65)
    static let request = Tone(red: 0.49, green: 0.75, blue: 1.0)
    static let finished = Tone(red: 0.70, green: 0.73, blue: 0.79)
    static let work = running.color
    static let attention = request.color
    static let accent = attention
    static let secondary = Color.white.opacity(0.72)
    static let muted = Color.white.opacity(0.58)
}
