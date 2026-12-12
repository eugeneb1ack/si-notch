import SwiftUI
import SINotchCore

/// Fixed sRGB colors for the island's dark surface. Warm amber is reserved
/// for attention. Never depend on a process-randomized hash for model colors.
enum SessionTint {
    static func effort(_ name: String) -> UInt32 {
        switch name.lowercased().replacingOccurrences(of: "-", with: "") {
        case "off": return 0xA9AFB7
        case "none": return 0xC2BBAF
        case "minimal": return 0xAECEC3
        case "low": return 0x9BE0A4
        case "medium": return 0x64DFD6
        case "high": return 0x77C4FF
        case "xhigh": return 0xABACFF
        case "max": return 0xE1A7FF
        case "ultra": return 0xFF9DC7
        case "persistent": return 0xE3DE87
        default: return 0xC4CCD6
        }
    }

    static func model(_ name: String) -> UInt32 {
        let key = name.lowercased()
        let colors: [UInt32]
        if key.contains("gpt") || key.contains("codex") {
            colors = [0x82D8FF, 0x79E0C6, 0x9EBEFF, 0xA7E0E7, 0xB2E4BC, 0x8ACCF3]
        } else if key.contains("claude") {
            colors = [0xE9B4A0, 0xFFC6BE, 0xEDADC0, 0xE6C5AC]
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

struct SessionTraits: View {
    let model: AppModel
    let session: AgentSession
    let info: SessionCardContent
    @AppStorage("showModel") private var showModel = true
    @AppStorage("showReasoning") private var showReasoning = true
    @AppStorage("fontSize") private var fontSize = 11.0

    var body: some View {
        let name = model.configuredThread(session)?.model ?? info.modelName
        let effort = model.configuredThread(session)?.effort ?? info.reasoningEffort
        if (showModel && name != nil) || (showReasoning && effort != nil) {
            HStack(spacing: 6) {
                if showModel, let name {
                    badge(name, icon: "cpu", rgb: SessionTint.model(name)).help(name)
                }
                if showReasoning, let effort {
                    let detail = info.reasoningEffort.flatMap { $0 == effort ? nil : L10n.tr("session.effortDifference", effort, $0) }
                    badge(effort, icon: "brain", rgb: SessionTint.effort(effort))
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
        .foregroundStyle(color).padding(.horizontal, 7).padding(.vertical, 3)
        .background(color.opacity(0.10), in: Capsule())
    }
}
