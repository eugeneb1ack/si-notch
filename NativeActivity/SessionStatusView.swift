import SwiftUI
import ImageIO

/// WidgetKit owns the system capsule. Match the *content* of the external
/// display island without imposing its frame, adding glass or running a timer.
struct SessionStatusView: View {
    static let sessionsURL = URL(string: "si-notch://sessions")!
    enum Style { case mark, count, expanded }
    let summary: LiveSessionCounts
    let companion: String?
    let style: Style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    private var needsAttention: Bool { summary.attention > 0 }
    private var needsApproval: Bool { summary.needsApproval && needsAttention }
    private var tint: Color { !summary.hasWork ? secondary : needsAttention ? NotchPalette.attention : NotchPalette.work }
    private var headline: LocalizedStringKey {
        if !summary.hasWork { return "All quiet" }
        if needsApproval { return "Approval needed" }
        return needsAttention ? "Input needed" : "Working"
    }
    private var symbol: String { !summary.hasWork ? "circle.dotted" : needsApproval ? "hand.raised" : needsAttention ? "bubble.left" : "waveform" }
    private var pose: String { !summary.hasWork ? "idle" : needsApproval ? "approval" : needsAttention ? "waiting" : "working" }
    private func transition(_ n: Int) -> ContentTransition { reduceMotion ? .identity : .numericText(value: Double(n)) }
    private var secondary: Color { colorScheme == .dark ? NotchPalette.secondary : .secondary }

    // Named images normally live in an asset catalog. The package instead bakes
    // these files from the shipping sprite generator for the SDK being built.
    private var companionImage: CGImage? {
        guard let companion else { return nil }
        let suffix = displayScale >= 2 ? "@2x" : ""
        guard let url = Bundle.main.url(forResource: "live-\(companion)-\(pose)\(suffix)", withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    @ViewBuilder private var mark: some View {
        if let image = companionImage {
            Image(decorative: image, scale: displayScale >= 2 ? 2 : 1)
                .renderingMode(.original).resizable().interpolation(.none).scaledToFit()
                .frame(width: 20, height: 20)
        } else {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
        }
    }

    private var providerName: Text {
        if let provider = summary.provider { return Text(verbatim: provider.displayName) }
        return Text("Agent")
    }
    private var countText: String { summary.countForFocus > 99 ? "99+" : String(summary.countForFocus) }

    @ViewBuilder private var focusedHeadline: some View {
        if summary.hasWork {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) {
                    providerName
                    Text(verbatim: "·").foregroundStyle(secondary).accessibilityHidden(true)
                    Text(headline).foregroundStyle(tint)
                    if summary.countForFocus > 1 { focusBadge }
                }.lineLimit(1).fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        providerName.lineLimit(1)
                        if summary.countForFocus > 1 { focusBadge }
                    }
                    Text(headline).foregroundStyle(tint).fixedSize(horizontal: false, vertical: true)
                }
            }.font(.headline.weight(.semibold))
        } else {
            Text(headline).font(.headline).foregroundStyle(secondary)
        }
    }

    private var focusBadge: some View {
        Text(verbatim: countText)
            .font(.caption2.weight(.semibold)).monospacedDigit()
            .foregroundStyle(tint)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(tint.opacity(0.13), in: Capsule())
            .contentTransition(transition(summary.countForFocus))
            .accessibilityLabel(Text("Selected sessions"))
            .accessibilityValue(Text(verbatim: String(summary.countForFocus)))
    }

    private var remainder: Text? {
        let waiting = summary.otherWaiting, working = summary.otherWorking
        if waiting > 0 && working > 0 { return Text("Other waiting: \(waiting) · Working: \(working)") }
        if waiting > 0 { return Text("Other waiting: \(waiting)") }
        if working > 0 { return Text("Other working: \(working)") }
        return nil
    }

    private var expandedLabel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 9) {
                mark.accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    focusedHeadline
                    if let remainder {
                        remainder.font(.caption).foregroundStyle(secondary)
                            .monospacedDigit().lineLimit(2)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.forward")
                    .font(.caption2).foregroundStyle(secondary).accessibilityHidden(true)
            }.accessibilityElement(children: .combine)
            Text("Open Sessions").font(.caption2.weight(.medium))
                .foregroundStyle(colorScheme == .dark ? NotchPalette.accent : .primary)
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    var body: some View {
        switch style {
        case .mark:
            mark.accessibilityLabel(Text(headline))
        case .count:
            if let count = summary.compactCount {
                Text(verbatim: count > 99 ? "99+" : "\(count)")
                    .font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(tint)
                    .contentTransition(transition(count))
                    .accessibilityLabel(Text(needsAttention ? LocalizedStringKey("Attention") : LocalizedStringKey("Working")))
                    .accessibilityValue(Text(verbatim: "\(count)"))
            }
        case .expanded:
            Link(destination: Self.sessionsURL) { expandedLabel }
                .buttonStyle(.plain)
        }
    }
}
