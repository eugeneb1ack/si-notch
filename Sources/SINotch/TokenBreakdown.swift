import SwiftUI

struct TokenComposition {
    struct Part: Identifiable {
        let id: String
        let value: Int
        let color: Color

        func charge(_ cost: APICost) -> Double {
            switch id {
            case "task.freshInput": return cost.fresh
            case "tokens.cached": return cost.cached
            case "task.input": return cost.fresh + cost.cached
            default: return cost.output
            }
        }
    }
    let parts: [Part]

    init(_ counts: TokenCounts) {
        let output = Part(id: "task.output", value: counts.output, color: .orange)
        // Only split the input when every contributing source reported a cache count.
        if let cached = counts.cached, cached >= 0, cached <= counts.input {
            parts = [Part(id: "task.freshInput", value: counts.input - cached, color: .mint),
                     Part(id: "tokens.cached", value: cached, color: .blue), output]
        } else {
            parts = [Part(id: "task.input", value: counts.input, color: .mint), output]
        }
    }
}

struct TokenBreakdown: View {
    let counts: TokenCounts?
    var title = "tokens.total"
    var note: String?
    var cost: APICost?
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.tr(title)).font(.callout.weight(.medium)).foregroundStyle(SettingsPalette.secondary)
                    Text(counts.map { TokenFormat.exact($0.total) } ?? "—")
                        .font(.system(size: 29, weight: .semibold, design: .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.65).textSelection(.enabled)
                }
                Spacer(minLength: 6)
                if let cost {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(L10n.tr("price.title")).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                        Text(cost.label(for: counts))
                            .font(.system(size: 23, weight: .semibold, design: .rounded)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.7).textSelection(.enabled)
                    }
                    .padding(.trailing, 6)
                    .help(L10n.tr("price.help"))
                }
                Button { expanded.toggle() } label: {
                    HStack(spacing: 5) {
                        Text(L10n.tr("task.details"))
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2)
                    }
                }.buttonStyle(NotchActionButtonStyle()).accessibilityValue(Text(expanded ? "−" : "+"))
            }
            if let counts {
                let parts = TokenComposition(counts).parts
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Color.primary.opacity(0.08)
                        HStack(spacing: 0) {
                            ForEach(parts) { part in
                                part.color.frame(width: geometry.size.width * Double(part.value) / max(1, Double(counts.total)))
                            }
                        }
                    }.clipShape(Capsule())
                }.frame(height: 8).accessibilityHidden(true)
                HStack(alignment: .top, spacing: 10) {
                    ForEach(parts) { part in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 5) {
                                Circle().fill(part.color).frame(width: 7, height: 7)
                                Text(L10n.tr(part.id)).foregroundStyle(SettingsPalette.secondary)
                            }.font(.caption)
                            Text(TokenFormat.exact(part.value)).font(.system(size: 15, weight: .medium))
                                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65).textSelection(.enabled)
                            if let cost, cost.pricedTokens > 0 {
                                Text(APICost.dollars(part.charge(cost))).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
                    }
                }
            } else {
                Text(L10n.tr("task.notReported")).font(.callout).foregroundStyle(SettingsPalette.secondary)
            }
            if let cost, let counts, cost.pricedTokens < counts.total {
                Text(cost.pricedTokens == 0 ? L10n.tr("price.unavailable") :
                    L10n.tr("price.partial", TokenFormat.exact(cost.pricedTokens), TokenFormat.exact(counts.total)))
                    .font(.caption).foregroundStyle(SettingsPalette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if expanded {
                Divider()
                if cost != nil { helpText("price.help") }
                if let counts {
                    line("task.input", counts.input, "task.inputHelp")
                    line("tokens.cached", counts.cached, "task.cacheHelp", subset: true)
                    line("tokens.cacheWrite", counts.cacheWrite, "task.cacheWriteHelp", subset: true)
                    line("task.output", counts.output, "task.outputHelp")
                    line("tokens.reasoning", counts.reasoning, "task.reasoningHelp", subset: true)
                }
                if let note { helpText(note) }
                helpText("tokens.breakdownHelp")
                helpText("task.tokenHelp")
            }
        }.padding(16).background(SettingsPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func helpText(_ key: String) -> some View {
        Text(L10n.tr(key)).font(.caption).foregroundStyle(SettingsPalette.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func line(_ key: String, _ number: Int?, _ hint: String, subset: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            if subset { Image(systemName: "arrow.turn.down.right").font(.caption).foregroundStyle(.secondary) }
            Text(L10n.tr(key)).fontWeight(subset ? .regular : .semibold)
            Spacer()
            Text(number.map(TokenFormat.exact) ?? "—").monospacedDigit().textSelection(.enabled)
                .accessibilityLabel(number.map(TokenFormat.exact) ?? L10n.tr("task.notReported"))
        }.font(.callout).padding(.leading, subset ? 10 : 0).help(L10n.tr(hint))
    }
}
