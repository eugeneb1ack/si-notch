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
        var numberWidth: CGFloat { count > 99 ? 17 : count > 9 ? 11 : 6 }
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
    // Keep room for the leftmost menu extra. Two states share one column.
    var width: CGFloat {
        let items = indicators
        if items.count <= 2 {
            let symbols: CGFloat = items.map(\.count).max() ?? 0 > 9 ? 5 : 10
            return max(19, (items.map(\.numberWidth).max() ?? 0) + symbols + 3) + (channelError ? 10 : 0)
        }
        return max(19, columnWidth(0) + columnWidth(1) + 7) + (channelError ? 10 : 0)
    }

    func columnWidth(_ index: Int) -> CGFloat {
        let items = indicators
        return stride(from: index, to: items.count, by: 2).map { items[$0].numberWidth }.max() ?? 0
    }
}

struct CompactIndicators: View {
    let summary: CompactSummary

    var body: some View {
        let items = summary.indicators
        HStack(spacing: 2) {
            if summary.channelError {
                Image(systemName: "bolt.slash.fill").font(.system(size: 8)).foregroundStyle(.red)
            }
            if items.isEmpty && !summary.channelError {
                Circle().fill(NotchPalette.muted).frame(width: 5, height: 5)
            } else if items.count <= 2 {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        HStack(spacing: 2) {
                            if item.count < 10 {
                                Image(systemName: item.symbol)
                                    .font(.system(size: item.id == .idle ? 4 : 7, weight: .semibold))
                            } else {
                                Circle().frame(width: 3, height: 3)
                            }
                            number(item, size: items.count == 1 ? 10 : 9)
                        }.foregroundStyle(item.id.tint).frame(height: 11)
                    }
                }
            } else {
                VStack(spacing: 0) {
                    row(items.prefix(2))
                    row(items.dropFirst(2))
                }
            }
        }.frame(width: summary.width)
    }

    private func number(_ item: CompactSummary.Indicator, size: CGFloat) -> some View {
        Text(item.text).font(.system(size: size, weight: .semibold, design: .rounded))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
    }

    private func row(_ items: ArraySlice<CompactSummary.Indicator>) -> some View {
        HStack(spacing: 3) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                number(item, size: 9).foregroundStyle(item.id.tint)
                    .frame(width: summary.columnWidth(index), height: 11)
            }
        }
    }
}
