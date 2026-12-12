import SINotchCore

extension LiveSessionCounts {
    /// Called only with the app's already-filtered visible task sessions.
    /// No recency ties: streaming events and changed titles don't make cards
    /// alternate between agents when the decision-relevant state is unchanged.
    static func includesStatus(_ status: AgentStatus) -> Bool {
        switch status {
        case .approval, .waiting, .working: return true
        default: return false
        }
    }

    static func project(_ sessions: some Sequence<AgentSession>) -> LiveSessionCounts {
        var bins: [AgentStatus: [LiveSessionProvider?: Int]] = [:]
        for session in sessions {
            guard includesStatus(session.status) else { continue }
            let canonical = ProviderArtwork.canonical(session.provider)
            let provider = LiveSessionProvider(rawValue:
                canonical == "codex" && session.isWorkSession == true ? "work" : canonical)
            bins[session.status, default: [:]][provider, default: 0] += 1
        }
        func total(_ state: AgentStatus) -> Int { bins[state]?.values.reduce(0, +) ?? 0 }
        let working = total(.working), approval = total(.approval), waiting = total(.waiting)
        let dominant: AgentStatus = approval > 0 ? .approval : waiting > 0 ? .waiting : .working
        let providers = bins[dominant] ?? [:]
        // Use a known provider whenever the highest-priority state has one.
        // Other known and unknown sessions are represented by counts only.
        var bestProvider: LiveSessionProvider?
        var bestCount = 0
        for (provider, count) in providers {
            guard let provider else { continue }
            let winsTie = bestProvider.map { provider.rawValue < $0.rawValue } ?? true
            if count > bestCount || (count == bestCount && winsTie) {
                bestProvider = provider
                bestCount = count
            }
        }
        let count = bestProvider == nil ? total(dominant) : bestCount
        let attention = approval + waiting
        return .init(working: working, attention: attention, needsApproval: approval > 0,
                     provider: bestProvider, focusedCount: count == (attention > 0 ? attention : working) ? nil : count)
    }
}
