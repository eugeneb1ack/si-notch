import SwiftUI
import SINotchCore

/// Muted sRGB colors for the island's dark surface. Model colors must be stable across launches.
enum SessionTint {
    static func effort(_ name: String) -> UInt32 {
        switch name.lowercased().replacingOccurrences(of: "-", with: "") {
        case "off": return 0xA9AFB7
        case "none": return 0xC2BBAF
        case "minimal": return 0xAECEC3
        case "low": return 0xACD9AC
        case "medium": return 0x8AD7D0
        case "high": return 0x87C9F8
        case "xhigh": return 0xB1BAFF
        case "max": return 0xD6B2FD
        case "ultra": return 0xEFAECA
        case "persistent": return 0xE3DE87
        default: return 0xC4CCD6
        }
    }

    static func model(_ name: String) -> UInt32 {
        let key = name.lowercased()
        let colors: [UInt32]
        if key.contains("gpt") || key.contains("codex") {
            colors = [0xA2C9ED, 0x97D4CC, 0xAABFEC, 0xA3D5E3, 0x9AD8C5, 0x95C1EA]
        } else if key.contains("claude") {
            colors = [0xE5B69E, 0xEBBCAE, 0xEDADC0, 0xE6C5AC]
        } else if key.contains("gemini") {
            colors = [0xAAACFF, 0x9CC6FF, 0xD1B1FF, 0x94D5FC]
        } else {
            colors = [0x8DCCD9, 0xB7D999, 0xC1B2EA, 0xE9ACC6, 0x9AC3F6, 0xC8D1A0, 0x94DCC3]
        }
        let hash = key.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        return colors[Int(hash) % colors.count]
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
        let rim = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let violet = SessionTint.color(0xB09BFF)
        let rose = SessionTint.color(0xFF99CF)
        ZStack {
            rim.fill(LinearGradient(colors: [violet.opacity(0.23), rose.opacity(0.14)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing))
            rim.strokeBorder(LinearGradient(colors: [violet.opacity(0.62), rose.opacity(0.46)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.75)
            if highlight == .orbit && visible {
                // Restored sessions can share a start time. Offset their lights
                // without restarting an orbit when cards are reordered.
                let phase = Double(sessionID.hashValue & 255) / 256 * UltraHighlight.period
                GeometryReader { bounds in
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { clock in
                        Circle().fill(RadialGradient(colors: [.white, rose, violet.opacity(0.55), .clear],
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
                    badge(name, icon: "cpu", rgb: SessionTint.model(name)).help(name)
                }
                if showReasoning, let effort {
                    let detail = info.reasoningEffort.flatMap { $0 == effort ? nil : L10n.tr("session.effortDifference", effort, $0) }
                    let highlight = UltraHighlight(effort: effort, status: session.status,
                        visible: model.expanded && model.canDrawPanel, paused: model.paused, reduceMotion: reduceMotion)
                    badge(effort, icon: effort.lowercased() == "ultra" ? "sparkles" : "brain",
                          rgb: highlight == .none ? SessionTint.effort(effort) : 0xFFD6EA)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background {
                            if highlight == .none {
                                RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.065))
                            } else {
                                UltraSurface(highlight: highlight, sessionID: session.id)
                            }
                        }
                        .layoutPriority(1).help(detail ?? effort).accessibilityLabel(detail ?? effort)
                }
            }
        }
    }

    private func badge(_ label: String, icon: String, rgb: UInt32) -> some View {
        let color = SessionTint.color(rgb)
        return HStack(spacing: 4) {
            Image(systemName: icon)
            Text(label).lineLimit(1).truncationMode(.middle)
        }
        .font(.system(size: max(10, min(13, fontSize - 1)), weight: .medium))
        .foregroundStyle(color)
    }
}
