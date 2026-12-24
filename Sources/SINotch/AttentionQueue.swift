import Foundation
import SINotchCore

struct AttentionItem: Identifiable {
    struct ID: Hashable {
        let sessionID: String
        let requestID: String?
    }
    let session: AgentSession
    let request: AgentInteraction?
    var expired: CodexInteraction?
    var id: ID { ID(sessionID: session.id, requestID: request?.id ?? expired?.id) }
    var status: AgentStatus {
        guard let request else { return session.status }
        return request.isApproval ? .approval : .waiting
    }
    var priority: Int { request != nil ? 0 : status == .failed ? 2 : 1 }
}

extension AgentSession {
    var needsAttention: Bool {
        [.approval, .waiting, .failed].contains(status) && lastEventID?.hasPrefix("interaction-submitted:") != true
    }
}

@MainActor extension AppModel {
    func expiredQuestions(for session: AgentSession) -> [CodexInteraction] {
        guard pending[session.id] == nil, let thread = configuredThread(session) else { return [] }
        let now = ProcessInfo.processInfo.systemUptime
        return thread.requests.filter { !$0.isApproval && $0.expiresAt <= now }
    }

    var attentionItems: [AttentionItem] {
        let now = ProcessInfo.processInfo.systemUptime
        return sessions.filter(\.needsAttention).flatMap { session -> [AttentionItem] in
            let requests = interactions(for: session.id).filter { $0.expiresAt > now }
            let expired = expiredQuestions(for: session)
            if requests.isEmpty && expired.isEmpty { return [.init(session: session, request: nil)] }
            return requests.map { .init(session: session, request: $0) } +
                expired.map { .init(session: session, request: nil, expired: $0) }
        }.sorted { a, b in
            if a.priority != b.priority { return a.priority < b.priority }
            if let x = a.request, let y = b.request {
                if x.expiresAt != y.expiresAt { return x.expiresAt < y.expiresAt }
                if a.session.id == b.session.id { return false } // Maintain the provider's order.
            }
            if a.session.createdAt != b.session.createdAt { return a.session.createdAt < b.session.createdAt }
            return a.session.id < b.session.id
        }
    }

    func selectAttention(_ id: AttentionItem.ID) {
        guard attentionItems.contains(where: { $0.id == id }) else { return }
        selectedAttention = id
        selectSession(id.sessionID)
    }

    // Kept only for active requests in this process. Secret fields live only
    // in the editor, and never travel between cards or survive dismissal.
    func rememberDraft(_ answers: [String: String], for request: AgentInteraction) {
        guard interactions(for: request.sessionID).contains(request),
              request.expiresAt > ProcessInfo.processInfo.systemUptime else { return }
        let keys = Set(request.questions.filter { !$0.secret }.map(\.id))
        let values = answers.filter { keys.contains($0.key) && !$0.value.isEmpty && $0.value.utf8.count <= AgentInteraction.maxAnswerBytes }
        interactionDrafts[request.id] = values.isEmpty ? nil : values
    }

    func pruneDrafts() {
        guard !interactionDrafts.isEmpty else { return }
        let active = Set(pending.values.map(\.token) + codexInteractions.values.flatMap { $0.map(\.id) })
        interactionDrafts = interactionDrafts.filter { active.contains($0.key) }
    }
}
