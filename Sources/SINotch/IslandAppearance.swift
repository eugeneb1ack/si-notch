import SwiftUI

/// Older saved translucent choices migrate to a solid black camera surface.
/// The island itself stays opaque.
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
