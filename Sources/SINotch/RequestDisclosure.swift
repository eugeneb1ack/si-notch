import SwiftUI
import SINotchCore

/// The same compact disclosure row works inside live Sessions and History.
/// Only the expanded branch mounts the body (and hence can request its text).
struct RequestDisclosure<Details: View>: View {
    let id: UUID
    let title: String
    let startedAt: Date?
    let status: AgentStatus?
    let continuation: Bool
    let expanded: Bool
    let toggle: () -> Void
    @ViewBuilder var details: () -> Details

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    if let status {
                        Image(systemName: status.historySymbol).font(.system(size: 9, weight: .medium))
                            .foregroundStyle(status.tint).frame(width: 12)
                            .accessibilityHidden(true)
                    }
                    Text(title)
                        .font(.system(size: 11, weight: expanded ? .medium : .regular))
                        .foregroundStyle(expanded ? Color.white : NotchDesign.secondary)
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    if continuation {
                        Text(L10n.tr("request.continuation"))
                            .font(.system(size: 9, weight: .medium)).lineLimit(1)
                            .foregroundStyle(NotchDesign.secondary)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(.white.opacity(0.05), in: Capsule())
                            .fixedSize()
                    }
                    if let startedAt {
                        Group {
                            if Calendar.current.isDateInToday(startedAt) { Text(startedAt, style: .time) }
                            else { Text(startedAt, format: .dateTime.day().month(.defaultDigits).hour().minute()) }
                        }
                        .font(.system(size: 10)).monospacedDigit().lineLimit(1).fixedSize()
                        .foregroundStyle(NotchDesign.muted)
                    }
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold)).foregroundStyle(NotchDesign.muted)
                        .frame(width: 9).accessibilityHidden(true)
                }
                .padding(.horizontal, 9).frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue([status?.historyLabel, L10n.tr(expanded ? "request.expanded" : "request.collapsed")]
                .compactMap { $0 }.joined(separator: ", "))
            .accessibilityIdentifier("request-disclosure-\(id)")
            if expanded {
                details().padding(.horizontal, 9).padding(.top, 4).padding(.bottom, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(.white.opacity(expanded ? 0.055 : 0.027), in: RoundedRectangle(cornerRadius: 7))
    }
}

struct RequestDisclosureMore: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(L10n.tr("request.showMore"), systemImage: "chevron.down")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(NotchDesign.secondary)
                .padding(.horizontal, 9).frame(minHeight: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Shared selected-session projection. Data is requested only while this
/// surface is visible; the inactive outer row never mounts a timeline client.
struct SessionRequestList: View {
    let history: HistoryController
    let sessionKey: String
    let visible: Bool
    var showsHeading = true
    var matching = ""
    var fontSize: Double = 11
    var fallbackPrompt: String?
    var currentTurnID: String?
    var openRecord: (UUID) -> Void
    @StateObject private var timeline: HistorySessionTimeline

    init(history: HistoryController, sessionKey: String, visible: Bool,
         showsHeading: Bool = true, matching: String = "", fontSize: Double = 11,
         fallbackPrompt: String? = nil, currentTurnID: String? = nil,
         timeline: @autoclosure @escaping @MainActor () -> HistorySessionTimeline = HistorySessionTimeline(),
         openRecord: @escaping (UUID) -> Void) {
        self.history = history
        self.sessionKey = sessionKey
        self.visible = visible
        self.showsHeading = showsHeading
        self.matching = matching
        self.fontSize = fontSize
        self.fallbackPrompt = fallbackPrompt
        self.currentTurnID = currentTurnID
        self.openRecord = openRecord
        _timeline = StateObject(wrappedValue: timeline())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // The live store can observe a named work turn before the archive
            // index publishes it. Never relabel the session's original prompt
            // as the active request or synthesize a second transcript row.
            if let currentTurnID, visible, history.policy.enabled, !timeline.containsTurn(currentTurnID) {
                Label(L10n.tr("request.currentPending"), systemImage: "clock")
                    .font(.system(size: 10)).foregroundStyle(NotchDesign.secondary)
                    .padding(.vertical, 3)
            }
            if !timeline.rows.isEmpty {
                if showsHeading {
                    Text(L10n.tr("request.recordsCount", timeline.totalCount))
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(NotchDesign.muted)
                        .padding(.bottom, 1)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(timeline.rows) { row in
                    RequestDisclosure(id: row.id, title: row.historyTitle,
                        startedAt: row.startedAt, status: row.status,
                        continuation: timeline.isContinuation(row), expanded: timeline.expandedID == row.id,
                        toggle: { timeline.toggle(row.id) }) {
                        requestBody(row)
                    }
                }
                if timeline.hasMore { RequestDisclosureMore(action: timeline.showMore) }
            } else if let fallbackPrompt {
                SessionFallbackPrompt(prompt: fallbackPrompt, fontSize: fontSize)
            } else if !showsHeading, timeline.loading {
                ProgressView().controlSize(.small).padding(8)
            } else if !showsHeading, timeline.error {
                Text(L10n.tr("history.error")).font(.system(size: 10))
                    .foregroundStyle(NotchDesign.secondary).padding(8)
            }
        }
        .onAppear(perform: synchronize)
        .onChange(of: visible) { _, _ in synchronize() }
        .onChange(of: sessionKey) { _, _ in synchronize() }
        .onChange(of: matching) { _, _ in synchronize() }
        .onDisappear { timeline.deactivate() }
    }

    private func synchronize() {
        if visible { timeline.activate(history, sessionKey: sessionKey, matching: matching) }
        else { timeline.deactivate() }
    }

    @ViewBuilder
    private func requestBody(_ row: HistorySummary) -> some View {
        if let entry = timeline.detail, entry.id == row.id {
            let excerpt = RequestTranscriptExcerpt(entry)
            VStack(alignment: .leading, spacing: 7) {
                if let prompt = excerpt.prompt {
                    detailBlock(prompt, role: .user)
                } else {
                    Text(L10n.tr("request.noPrompt")).font(.system(size: 11))
                        .foregroundStyle(NotchDesign.secondary)
                }
                if let reply = excerpt.reply { detailBlock(reply, role: .assistant) }
                if excerpt.hasMultiplePrompts {
                    Text(L10n.tr("request.moreMessages")).font(.system(size: 10))
                        .foregroundStyle(NotchDesign.secondary)
                }
                Button { openRecord(row.id) } label: {
                    Label(L10n.tr("request.openRecord"), systemImage: "arrow.up.forward")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(NotchDesign.accent)
                        .padding(.vertical, 3).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("request-record-\(row.id.uuidString)")
            }
        } else if timeline.loading {
            ProgressView().controlSize(.small).padding(.vertical, 3)
        } else {
            Text(L10n.tr(timeline.error ? "history.error" : "request.noContent"))
                .font(.system(size: 11)).foregroundStyle(NotchDesign.secondary)
        }
    }

    private func detailBlock(_ text: String, role: AgentHistoryItem.Role) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(role.historyLabel, systemImage: role.historySymbol)
                .font(.system(size: 9, weight: .medium)).foregroundStyle(NotchDesign.muted)
            Text(text).font(.system(size: max(10, min(16, fontSize)))).lineSpacing(2).lineLimit(5)
                .foregroundStyle(NotchDesign.secondary).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Compatibility for sources that only expose the one original task. Its
/// content is not represented as a counted or classified request.
struct SessionFallbackPrompt: View {
    let prompt: String
    let fontSize: Double
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            Text(prompt).font(.system(size: max(10, min(16, fontSize)))).foregroundStyle(NotchDesign.secondary)
                .lineSpacing(3).lineLimit(6).textSelection(.enabled)
        } label: {
            Text(L10n.tr("session.task")).font(.system(size: 10, weight: .medium)).foregroundStyle(NotchDesign.muted)
        }
        .tint(NotchDesign.muted).padding(.top, 2)
        .transaction { $0.animation = nil; $0.disablesAnimations = true }
    }
}

/// Preview, not a new transcript. Keep unattributed titles/commands out of
/// the answer block; the existing detailed record gives all retained items.
struct RequestTranscriptExcerpt: Equatable {
    let prompt: String?
    let reply: String?
    let hasMultiplePrompts: Bool

    init(_ entry: HistoryEntry) {
        let prompts = entry.items.indices.filter { entry.items[$0].role == .user }
        hasMultiplePrompts = prompts.count > 1
        prompt = prompts.first.map { entry.items[$0].text }
        // Legacy/partial records can aggregate more than one user message.
        // A reply cannot be assigned to the opening question in that case.
        reply = prompts.count == 1 ? entry.items.suffix(from: prompts[0] + 1)
            .last(where: { $0.role == .assistant })?.text : nil
    }
}
