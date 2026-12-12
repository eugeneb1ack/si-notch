import Foundation
import Combine

enum SessionLiveStartError: Error { case visibility }

@MainActor
protocol SessionLiveBackend: AnyObject {
    func start(_ counts: LiveSessionCounts) throws -> String
    func update(id: String, counts: LiveSessionCounts) async
    func end(id: String) async
    func waitForDismissal(id: String) async
    func matchesWidgetNavigation(id: String, token: UUID) -> Bool
    func currentIDs() -> [String]
    var visibleActivityIDs: [String] { get }
}

extension SessionLiveBackend {
    var visibleActivityIDs: [String] { currentIDs() }
    func matchesWidgetNavigation(id: String, token: UUID) -> Bool { false }
}

@MainActor
final class SessionLiveController: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var startFailed = false
    private(set) var visibilityRejected = false
    private let backend: any SessionLiveBackend
    private var id: String?
    private var desired: LiveSessionCounts?
    private var published: LiveSessionCounts?
    private var retired: [String] = []
    private var writer: Task<Void, Never>?

    init(backend: any SessionLiveBackend) { self.backend = backend }

    /// An interrupted launch does not silently resume tracking or hijack focus.
    func recover() {
        retired.append(contentsOf: backend.visibleActivityIDs.filter { $0 != id && !retired.contains($0) })
        reconcile()
    }

    /// The presentation policy calls this only when ActivityKit can start in foreground.
    func start(_ counts: LiveSessionCounts) {
        guard id == nil else { return }
        startFailed = false
        visibilityRejected = false
        do {
            id = try backend.start(counts)
            published = counts
            desired = counts
            running = true
        } catch SessionLiveStartError.visibility {
            visibilityRejected = true
        } catch { startFailed = true }
    }

    func refresh(_ counts: LiveSessionCounts) {
        guard let id else { return }
        // Respect dismissal via macOS without reviving the discarded activity.
        guard backend.currentIDs().contains(id) else { stop(); return }
        guard desired != counts else { return }
        desired = counts
        reconcile()
    }

    func stop() {
        guard let id else { return }
        retired.append(id)
        self.id = nil
        desired = nil
        published = nil
        running = false
        reconcile()
    }

    func acceptsWidgetNavigation(_ token: UUID) -> Bool {
        guard let id, running else { return false }
        return backend.matchesWidgetNavigation(id: id, token: token)
    }

    var isSystemSurfaceClear: Bool { backend.visibleActivityIDs.isEmpty }
    var currentSurfaceIDs: [String] { backend.visibleActivityIDs }
    var hasRegisteredOwnedActivity: Bool { id.map { backend.currentIDs().contains($0) } ?? false }

    func awaitSurfaceDismissal(_ previousIDs: [String]) async -> Bool {
        await waitForWrites()
        for id in previousIDs {
            guard !Task.isCancelled else { return false }
            await backend.waitForDismissal(id: id)
        }
        return !Task.isCancelled && isSystemSurfaceClear
    }

    var hasPendingWork: Bool { running || writer != nil }

    func waitForWrites() async { await writer?.value }

    private func reconcile() {
        guard writer == nil, !retired.isEmpty || desired != published else { return }
        writer = Task { @MainActor in
            while true {
                if !self.retired.isEmpty {
                    let old = self.retired.removeFirst()
                    await self.backend.end(id: old)
                } else if let id = self.id, let next = self.desired, next != self.published {
                    self.published = next
                    await self.backend.update(id: id, counts: next)
                } else { break }
            }
            self.writer = nil
        }
    }
}
