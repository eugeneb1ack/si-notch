#if SI_NATIVE_LIVE_ACTIVITY
import ActivityKit
import Foundation

@available(macOS 27.3, *)
struct NotchSessionAttributes: ActivityAttributes {
    let companion: String?
    let navigationToken: UUID?
    struct ContentState: Codable, Hashable {
        var working: Int
        var attention: Int
        var needsApproval: Bool
        var provider: LiveSessionProvider?
        var focusedCount: Int?

        var summary: LiveSessionCounts {
            .init(working: working, attention: attention, needsApproval: needsApproval,
                  provider: provider, focusedCount: focusedCount)
        }
    }
}

#if !SI_WIDGET_EXTENSION
@available(macOS 27.3, *)
@MainActor
final class NativeSessionBackend: SessionLiveBackend {
    typealias Session = Activity<NotchSessionAttributes>
    let defaults: UserDefaults
    // The public activities array is not a promise about animation/compositor
    // timing. Keep the real handle until its state becomes .dismissed; .ended
    // alone doesn't mean that the system presentation is gone.
    private var known: [String: Session] = [:]
    init(defaults: UserDefaults) { self.defaults = defaults }
    private func content(_ counts: LiveSessionCounts) -> ActivityContent<NotchSessionAttributes.ContentState> {
        ActivityContent(state: .init(working: counts.working, attention: counts.attention,
                                     needsApproval: counts.needsApproval, provider: counts.provider,
                                     focusedCount: counts.focusedCount), staleDate: nil)
    }
    func start(_ counts: LiveSessionCounts) throws -> String {
        let show = defaults.object(forKey: "showCompanion") as? Bool ?? true
        let style = CompanionStyle(rawValue: defaults.string(forKey: "companionStyle") ?? "") ?? .robot
        do {
            let session = try Session.request(attributes: .init(companion: show ? style.rawValue : nil, navigationToken: UUID()),
                                              content: content(counts), pushType: nil)
            known[session.id] = session
            return session.id
        } catch ActivityAuthorizationError.visibility {
            throw SessionLiveStartError.visibility
        }
    }
    private func sessions() -> [Session] {
        for session in Session.activities where known[session.id] == nil { known[session.id] = session }
        known = known.filter { $0.value.activityState != .dismissed }
        return Array(known.values)
    }
    func currentIDs() -> [String] {
        sessions().filter { $0.activityState != .ended }.map(\.id)
    }
    var visibleActivityIDs: [String] { sessions().map(\.id) }
    func matchesWidgetNavigation(id: String, token: UUID) -> Bool {
        sessions().contains { $0.id == id && $0.activityState != .ended && $0.attributes.navigationToken == token }
    }
    func waitForDismissal(id: String) async {
        // The caller captured an ID from visibleActivityIDs, which retains
        // the real Activity handle in known until the OS says .dismissed.
        // Being absent from Activity.activities or .ended is not sufficient.
        guard let session = sessions().first(where: { $0.id == id }) else { return }
        let updates = session.activityStateUpdates
        guard session.activityState != .dismissed else { return }
        for await state in updates {
            if state == .dismissed || Task.isCancelled { return }
        }
    }
    func update(id: String, counts: LiveSessionCounts) async {
        await sessions().first { $0.id == id }?.update(content(counts))
    }
    func end(id: String) async {
        await sessions().first { $0.id == id }?.end(nil, dismissalPolicy: .immediate)
    }
}
#endif
#endif
