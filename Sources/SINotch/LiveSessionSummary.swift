import Foundation

/// The system UI may receive only these known brands, never a connector's
/// display name or a provider string supplied by an integration.
enum LiveSessionProvider: String, Codable, Hashable, Sendable {
    case codex, work, pi, piRoam = "pi-roam", claude, opencode, hermes, gemini, copilot, cursor

    var displayName: String {
        switch self {
        case .codex: "Codex"
        case .work: "Work"
        case .pi: "Pi"
        case .piRoam: "Pi Roam"
        case .claude: "Claude Code"
        case .opencode: "OpenCode"
        case .hermes: "Hermes"
        case .gemini: "Gemini CLI"
        case .copilot: "Copilot CLI"
        case .cursor: "Cursor Agent"
        }
    }
}

/// The only dynamic session data sent to the OS. Keep compatibility with
/// activities from older builds: newly added fields are optional.
struct LiveSessionCounts: Codable, Hashable, Sendable {
    let working: Int
    let attention: Int
    var needsApproval = false
    var provider: LiveSessionProvider?
    var focusedCount: Int?

    var hasWork: Bool { working > 0 || attention > 0 }
    var compactCount: Int? { hasWork ? dominantCount : nil }
    var dominantCount: Int { attention > 0 ? attention : working }
    var countForFocus: Int { min(dominantCount, max(0, focusedCount ?? dominantCount)) }
    var otherWorking: Int { attention > 0 ? working : max(0, working - countForFocus) }
    var otherWaiting: Int { max(0, attention - countForFocus) }
}

/// An opaque invitation belongs to one active system card, not a session,
/// provider or project. A regular app URL never gets fullscreen admission.
enum LiveSessionsLink {
    static let base = URL(string: "si-notch://sessions")!
    private static let prefix = "si-notch://sessions/"

    static func url(token: UUID?) -> URL {
        guard let token else { return base }
        return URL(string: prefix + token.uuidString.lowercased())!
    }

    static func token(from url: URL) -> UUID? {
        let raw = url.absoluteString
        guard raw.hasPrefix(prefix), let token = UUID(uuidString: String(raw.dropFirst(prefix.count))),
              Self.url(token: token).absoluteString == raw else { return nil }
        return token
    }
}
