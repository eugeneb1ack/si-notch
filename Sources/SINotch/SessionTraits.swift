import SwiftUI
import SINotchCore

/// Muted sRGB colors for the island's dark surface. Model colors must be stable across launches.
enum SessionTint {
    static func effort(_ name: String) -> UInt32 {
        switch name.lowercased().replacingOccurrences(of: "-", with: "") {
        case "off": return 0xABACB3
        case "none": return 0xC5C7CE
        case "minimal": return 0xB6CADA
        case "low": return 0xA9D9BD
        case "medium": return 0x8DD8D4
        case "high": return 0x8BC7FA
        case "xhigh": return 0xACB4FF
        case "max": return 0xCEB7FF
        case "ultra": return 0xD5E5FF
        case "persistent": return 0xF0C2D5
        default: return 0xC5CDD8
        }
    }

    static func model(_ name: String) -> UInt32 {
        let key = name.lowercased()
        let colors: [UInt32]
        if key.contains("gpt") || key.contains("codex") {
            colors = [0xA0C6F6, 0x90C9ED, 0xB2BFF5, 0xA0DAE9, 0x8FC3FA, 0xA6BCDE]
        } else if key.contains("claude") {
            colors = [0xEFBCBA, 0xF0B4C2, 0xE1B4CB, 0xF5C5B7]
        } else if key.contains("gemini") {
            colors = [0xBDB6F3, 0xB3B7FF, 0xCDB3F2, 0xBAA5EF]
        } else {
            colors = [0x99D6DB, 0xAACCB6, 0xC3B7E2, 0xDDB5C9, 0x99BDE7, 0x9BC3C2, 0x91D4C7]
        }
        let hash = key.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        return colors[Int(hash) % colors.count]
    }

    // The glyph carries the full family color. Long names stay close to silver.
    static func modelLabel(_ rgb: UInt32) -> Color {
        func channel(_ value: UInt32) -> Double { (0.34 * Double(value & 255) + 0.66 * 208) / 255 }
        return Color(red: channel(rgb >> 16), green: channel(rgb >> 8), blue: channel(rgb))
    }

    static func color(_ value: UInt32) -> Color {
        Color(red: Double(value >> 16) / 255, green: Double((value >> 8) & 255) / 255,
              blue: Double(value & 255) / 255)
    }
}

enum UltraHighlight: Equatable {
    case none, still, orbit

    init(effort: String, status: AgentStatus, visible: Bool, paused: Bool, reduceMotion: Bool) {
        guard effort.lowercased() == "ultra", status == .working else { self = .none; return }
        self = visible && !paused && !reduceMotion ? .orbit : .still
    }

    static let period: TimeInterval = 3.2

    /// A slightly flattened orbit keeps the light close to the long edges.
    static func offset(time: TimeInterval, size: CGSize) -> CGSize {
        let angle = time.truncatingRemainder(dividingBy: period) * 2 * .pi / period
        let x = cos(angle)
        return CGSize(width: x * size.width * 0.49,
                      height: sin(angle) * (1 + 0.46 * x * x) * size.height * 0.49)
    }
}

private struct UltraSurface: View {
    let highlight: UltraHighlight
    let sessionID: String
    @State private var visible = false

    var body: some View {
        let rim = Capsule()
        let violet = SessionTint.color(0xB4BFFF)
        let ice = SessionTint.color(0x86CDFE)
        ZStack {
            rim.fill(LinearGradient(colors: [violet.opacity(0.19), ice.opacity(0.10)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing))
            rim.strokeBorder(LinearGradient(colors: [violet.opacity(0.46), ice.opacity(0.35)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.75)
            if highlight == .orbit && visible {
                // Restored sessions can share a start time. Offset their lights
                // without restarting an orbit when cards are reordered.
                let phase = Double(sessionID.hashValue & 255) / 256 * UltraHighlight.period
                GeometryReader { bounds in
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { clock in
                        Circle().fill(RadialGradient(colors: [.white, ice, violet.opacity(0.55), .clear],
                                                      center: .center, startRadius: 0, endRadius: 21))
                            .frame(width: 42, height: 42)
                            .offset(UltraHighlight.offset(time: clock.date.timeIntervalSinceReferenceDate + phase,
                                                          size: bounds.size))
                    }
                    .frame(width: bounds.size.width, height: bounds.size.height)
                }
                .mask {
                    rim.fill(.white.opacity(0.19))
                        .overlay(rim.strokeBorder(.white, lineWidth: 1))
                }
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct SessionTraits: View {
    @ObservedObject var model: AppModel
    let session: AgentSession
    let info: SessionCardContent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("showModel") private var showModel = true
    @AppStorage("showReasoning") private var showReasoning = true
    @AppStorage("fontSize") private var fontSize = 11.0

    var body: some View {
        let selected = model.selectedThreadSettings(session)
        let name = selected?.model ?? info.modelName
        let effort = selected?.effort ?? info.reasoningEffort
        if (showModel && name != nil) || (showReasoning && effort != nil) {
            HStack(spacing: 10) {
                if showModel, let name {
                    let rgb = SessionTint.model(name)
                    badge(name, icon: "cpu", tint: SessionTint.color(rgb), labelColor: SessionTint.modelLabel(rgb))
                        .help(name)
                }
                if showReasoning, let effort {
                    let detail = info.reasoningEffort.flatMap { $0 == effort ? nil : L10n.tr("session.effortDifference", effort, $0) }
                    let highlight = UltraHighlight(effort: effort, status: session.status,
                        visible: model.expanded && model.canDrawPanel, paused: model.paused, reduceMotion: reduceMotion)
                    let tint = SessionTint.color(SessionTint.effort(effort))
                    badge(effort, icon: effort.lowercased() == "ultra" ? "sparkles" : "brain",
                          tint: tint, labelColor: highlight == .none ? tint : .white)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background {
                            if highlight == .none {
                                Capsule().fill(tint.opacity(0.10))
                            } else {
                                UltraSurface(highlight: highlight, sessionID: session.id)
                            }
                        }
                        .layoutPriority(1).help(detail ?? effort).accessibilityLabel(detail ?? effort)
                }
            }
        }
    }

    private func badge(_ label: String, icon: String, tint: Color, labelColor: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(label).lineLimit(1).truncationMode(.middle).foregroundStyle(labelColor)
        }
        .font(.system(size: max(10, min(13, fontSize - 1)), weight: .medium))
    }
}
