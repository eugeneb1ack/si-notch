import Foundation
import SINotchCore

struct SessionActivity: Identifiable, Equatable {
    let id = UUID()
    let timestamp: Date
    let kind: AgentEventKind
    let tool: ToolActivity?
    let turnID: String?
    let message: String?

    init?(_ event: AgentEvent) {
        guard [.working, .toolStarted, .toolFinished, .toolFailed, .waiting,
               .approvalRequested, .completed, .failed].contains(event.kind) ||
            (event.kind == .usageUpdated && event.message != nil) else { return nil }
        timestamp = event.timestamp
        kind = event.kind
        tool = ToolActivity(event.toolName, command: event.toolCommand)
        turnID = event.turnID
        message = SessionSnippet.text(event.message, limit: 600)
    }

    func repeats(_ latest: String?) -> Bool {
        guard let message, let latest else { return false }
        // A bounded activity excerpt ends in an ellipsis added by SessionSnippet.
        return latest.hasPrefix(message) || (message.hasSuffix("…") && latest.hasPrefix(message.dropLast()))
    }

    var label: String {
        switch kind {
        case .toolStarted: return tool?.label ?? L10n.tr("session.activity.tool")
        case .toolFinished: return L10n.tr("session.activity.finished", tool?.detail ?? L10n.tr("session.activity.tool"))
        case .toolFailed: return L10n.tr("session.activity.failed", tool?.detail ?? L10n.tr("session.activity.tool"))
        case .waiting, .approvalRequested: return L10n.tr("Ждёт ответа")
        case .completed: return L10n.tr("Готово")
        case .failed: return L10n.tr("Ошибка")
        case .usageUpdated: return L10n.tr("session.latestUpdate")
        default: return tool?.label ?? L10n.tr("В работе")
        }
    }
}
