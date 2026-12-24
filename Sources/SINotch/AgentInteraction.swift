import Foundation

/// Provider-independent presentation contract. Adapters own wire payloads and
/// reply channels; the UI receives only the exact capabilities of this request.
struct AgentInteraction: Identifiable, Equatable {
    // Reserve the remaining server connections for live updates and status.
    static let maximumPending = 16

    static let maxAnswerBytes = 12_000
    static func validAnswer(_ text: String) -> Bool {
        text.utf8.count <= maxAnswerBytes && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    struct Question: Identifiable, Equatable {
        let id: String
        let title: String
        let options: [String]
        let optionDescriptions: [String]
        let secret: Bool
    }
    struct Action: Identifiable, Equatable {
        let id: String
        let label: String
        let destructive: Bool
    }
    let id: String
    let sessionID: String
    let detail: String
    let questions: [Question]
    let actions: [Action]
    let expiresAt: TimeInterval
    var isApproval: Bool { questions.isEmpty }

    func accepts(answers: [String: String]) -> Bool {
        !questions.isEmpty && Set(answers.keys) == Set(questions.map(\.id)) && questions.allSatisfy {
            guard let answer = answers[$0.id] else { return false }
            return AgentInteraction.validAnswer(answer)
        }
    }
}
