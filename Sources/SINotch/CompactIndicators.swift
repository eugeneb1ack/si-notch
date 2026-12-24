import SwiftUI
import SINotchCore

/// The queue includes failures. The compact view gives them their own slot
/// so a failed task never counts as a question as well.
struct CompactSummary: Equatable {
    var working = 0
    var waiting = 0
    var failed = 0
    var completed = 0
    var idle = 0
    var hasApproval = false
    var channelError = false

    var companion: AgentStatus {
        if channelError { return .failed }
        if working > 0 { return .working }
        if waiting > 0 { return hasApproval ? .approval : .waiting }
        if failed > 0 { return .failed }
        return completed > 0 ? .completed : .idle
    }

    struct Indicator: Identifiable {
        let id: AgentStatus
        let count: Int
        var text: String { count > 99 ? "99+" : String(count) }
        var width: CGFloat { count > 99 ? 31 : count > 9 ? 24 : 18 }
        var symbol: String {
            switch id {
            case .working: return "waveform"
            case .waiting: return "bubble.left.fill"
            case .failed: return "exclamationmark.triangle.fill"
            case .completed: return "checkmark"
            default: return "circle.fill"
            }
        }
    }
    var indicators: [Indicator] {
        let items: [Indicator] = [.init(id: .working, count: working), .init(id: .waiting, count: waiting),
                                  .init(id: .failed, count: failed), .init(id: .completed, count: completed)]
        let active = items.filter { $0.count > 0 }
        return active.isEmpty && idle > 0 ? [.init(id: .idle, count: idle)] : active
    }
    var width: CGFloat {
        let items = indicators
        let columns = items.count > 2 ? 2 : items.count
        let labels = (items.map(\.width).max() ?? 0) * CGFloat(columns)
        return max(18, labels + (columns == 2 ? 5 : 0) + 8 + (channelError ? 11 : 0))
    }
}

struct CompactIndicators: View {
    let summary: CompactSummary

    var body: some View {
        let items = summary.indicators
        let twoRows = items.count > 2
        let width = items.map(\.width).max() ?? 18
        HStack(spacing: 3) {
            if summary.channelError {
                Image(systemName: "bolt.slash.fill").font(.system(size: 8)).foregroundStyle(.red)
            }
            if items.isEmpty && !summary.channelError {
                Circle().fill(NotchPalette.muted).frame(width: 5, height: 5)
            } else {
                VStack(spacing: 0) {
                    row(items.prefix(2), width: width, compact: twoRows)
                    if twoRows { row(items.dropFirst(2), width: width, compact: true) }
                }
            }
        }.frame(width: summary.width)
    }

    private func row(_ items: ArraySlice<CompactSummary.Indicator>, width: CGFloat, compact: Bool) -> some View {
        HStack(spacing: 5) {
            ForEach(items) { item in
                HStack(spacing: 2) {
                    Image(systemName: item.symbol)
                        .font(.system(size: item.id == .idle ? 4 : 7, weight: .semibold))
                    Text(item.text).monospacedDigit().font(.system(size: compact ? 9 : 10, weight: .semibold))
                }
                .foregroundStyle(item.id.tint).lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: width, height: compact ? 12 : 15)
            }
        }
    }
}
