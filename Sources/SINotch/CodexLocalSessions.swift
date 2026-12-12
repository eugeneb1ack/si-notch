import Foundation
import SINotchCore
import SINotchTransport

/// Only IDs and times from already admitted rollouts. An accepted async tool
/// call stays open even while the agent continues using other tools.
struct CodexQuestionHints: Equatable {
    private var pending: [String: Date] = [:]
    private(set) var accepted: [String: Date] = [:]
    private var replied: Set<String> = []

    mutating func observe(_ item: [String: Any], at date: Date) {
        let call = item["call_id"] as? String
        switch item["type"] as? String {
        case "function_call" where item["name"] as? String == "request_user_input_async":
            if let call, call.utf8.count <= 160, pending.count < 32 { pending[call] = date }
        case "function_call_output":
            guard let call, let started = pending.removeValue(forKey: call),
                  let output = item["output"] as? String, output.utf8.count < 4096,
                  let result = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any],
                  result["accepted"] as? Bool == true, accepted.count < 32 else { return }
            accepted[call] = started
        case "message" where !accepted.isEmpty:
            if item["role"] as? String == "user" {
                let blocks = item["content"] as? [[String: Any]] ?? []
                let answers = blocks.compactMap { CodexDesktopState.replyQuestionIDs($0["text"] as? String ?? "") }.flatMap { $0 }
                if answers.isEmpty { replied.formUnion(accepted.keys) }
                for key in answers {
                    if let parts = try? JSONSerialization.jsonObject(with: Data(key.utf8)) as? [Any],
                       parts.count == 3, parts[0] as? String == "request_user_input_async", let id = parts[1] as? String {
                        accepted[id] = nil
                    }
                }
            } else if item["role"] as? String == "assistant", item["phase"] as? String != "analysis" {
                for id in replied { accepted[id] = nil }
                replied.removeAll()
            }
        default: break
        }
    }
}

struct CodexLocalHint: Equatable {
    let sessionID: String
    let turnID: String?
    let questions: [String: Date]
}

struct CodexLocalSession: Equatable {
    let id: String
    let turn: String
    let model: String?
    let effort: String?
    let title: String?
    let path: String?
    let requests: [CodexInteraction]
    let attention: AgentEventKind?
    let attentionID: String?
}

protocol CodexLocalRPC {
    func call(_ method: String, _ params: [String: Any]) throws -> [String: Any]
}

/// Attach only to an existing local daemon. Never start, resume, subscribe
/// to or take ownership of a thread. Never answer daemon approval RPCs.
final class CodexLocalClient: CodexLocalRPC {
    private let socket: LocalWebSocket
    private var sequence = 0

    init(timeout: TimeInterval = 4) throws {
        let control = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/app-server-control")
        let link = control.appendingPathComponent("app-server-control.sock")
        guard let resolved = realpath(link.path, nil) else { throw IPCError.disconnected }
        defer { free(resolved) }
        let socketURL = URL(fileURLWithPath: String(cString: resolved))
        let directory = socketURL.deletingLastPathComponent().path
        guard directory == control.path || directory == "/private/tmp/codex-daemon-\(getuid())" else {
            throw IPCError.invalidPath(directory)
        }
        socket = try LocalWebSocket(path: socketURL.path, timeout: timeout)
        _ = try call("initialize", ["clientInfo": ["name": "si-notch",
            "version": Bundle.main.infoDictionary?["SIReleaseVersion"] as? String ?? "0"],
            "capabilities": ["experimentalApi": true]])
        try socket.send(Data(#"{"method":"initialized"}"#.utf8))
    }

    func call(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        sequence += 1
        try socket.send(JSONSerialization.data(withJSONObject: ["method": method, "id": sequence, "params": params]))
        for _ in 0..<64 {
            guard let message = try JSONSerialization.jsonObject(with: socket.receive()) as? [String: Any] else { break }
            guard message["id"] as? Int == sequence, message["method"] == nil else { continue }
            guard let result = message["result"] as? [String: Any], message["error"] == nil else { break }
            return result
        }
        throw IPCError.invalidMessage
    }
}

enum CodexLocalSessions {
    /// A confirmed call in the active rollout can be shown even if the
    /// daemon is unreachable. It never grants a reply capability on its own.
    static func observedQuestion(_ hint: CodexLocalHint, previous: CodexLocalSession?) -> CodexLocalSession? {
        guard let turn = hint.turnID, let call = hint.questions.filter({ Date().timeIntervalSince($0.value) < 300 })
            .min(by: { $0.value < $1.value })?.key else { return nil }
        let source = previous?.turn == turn ? previous : nil
        return CodexLocalSession(id: hint.sessionID, turn: turn, model: source?.model, effort: source?.effort,
            title: source?.title, path: source?.path, requests: [], attention: .waiting,
            attentionID: source?.requests.first?.id ?? "async:" + call)
    }

    private static func latest(_ rpc: CodexLocalRPC, id: String, full: Bool) throws -> [String: Any] {
        let page = try rpc.call("thread/turns/list", ["threadId": id, "limit": 1, "sortDirection": "desc",
                                                     "itemsView": full ? "full" : "summary"])
        guard let turn = (page["data"] as? [[String: Any]])?.first, turn["status"] as? String == "inProgress",
              let turnID = turn["id"] as? String, UUID(uuidString: turnID) != nil else { throw IPCError.invalidMessage }
        return turn
    }

    static func snapshot(_ rpc: CodexLocalRPC, id: String, turnID: String? = nil) throws -> (String, CodexInteractionState) {
        let turn = try latest(rpc, id: id, full: true)
        guard let current = turn["id"] as? String, turnID == nil || turnID == current,
              let items = turn["items"] as? [[String: Any]] else { throw IPCError.invalidMessage }
        // Project only question metadata and reply identities. In particular,
        // command output and reasoning items never enter the interaction state.
        let relevant = items.filter { ["userMessage", "agentMessage"].contains($0["type"] as? String ?? "") }
        var state = CodexInteractionState()
        guard state.apply(["type": "snapshot", "revision": 1, "conversationState": ["id": id,
            "turns": [["turnId": current, "status": "inProgress", "items": relevant]]]]) else { throw IPCError.invalidMessage }
        return (current, state)
    }

    static func read(_ rpc: CodexLocalRPC, hint: CodexLocalHint, previous: CodexLocalSession?,
                     reuseQuestions: Bool = false, now: Date = Date(), uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) throws -> CodexLocalSession? {
        let id = hint.sessionID
        let result = try rpc.call("thread/read", ["threadId": id, "includeTurns": false])
        guard let thread = result["thread"] as? [String: Any], thread["id"] as? String == id,
              let status = thread["status"] as? [String: Any], status["type"] as? String == "active",
              CodexServiceSessionFilter.nativeClassification(source: thread["source"], threadSource: thread["threadSource"]) != true else { return nil }
        let flags = status["activeFlags"] as? [String] ?? []
        var turnID = hint.turnID
        var requests: [CodexInteraction] = []
        if reuseQuestions, let previous, !previous.requests.isEmpty, !hint.questions.isEmpty {
            turnID = previous.turn
            requests = previous.requests
        } else if !hint.questions.isEmpty {
            let (turn, state) = try snapshot(rpc, id: id, turnID: turnID)
            turnID = turn
            for var request in state.requests(sessionID: id) where !request.isApproval {
                guard let question = request.questions.first,
                      let key = try? JSONSerialization.jsonObject(with: Data(question.id.utf8)) as? [Any],
                      key.count == 3, let call = key[1] as? String, let stamp = hint.questions[call],
                      now.timeIntervalSince(stamp) >= -1 else { continue }
                // The five-minute deadline disables replies, not visibility.
                // Keep the original deadline even across monitor refreshes.
                request.expiresAt = previous?.requests.first(where: { $0.id == request.id })?.expiresAt ??
                    (uptime + 300 - max(0, now.timeIntervalSince(stamp)))
                request.local = true
                requests.append(request)
            }
        } else if turnID == nil {
            turnID = try latest(rpc, id: id, full: false)["id"] as? String
        }
        guard let turnID else { return nil }
        let attention: AgentEventKind? = flags.contains("waitingOnApproval") ? .approvalRequested :
            !requests.isEmpty || flags.contains("waitingOnUserInput") ? .waiting : nil
        return CodexLocalSession(id: id, turn: turnID, model: SessionSnippet.text(thread["model"], limit: 256),
            effort: SessionSnippet.text(thread["reasoningEffort"], limit: 128),
            title: SessionSnippet.text(thread["name"], limit: 160), path: SessionSnippet.text(thread["cwd"], limit: 4096),
            requests: requests, attention: attention,
            attentionID: requests.first(where: { $0.expiresAt > uptime })?.id ?? requests.first?.id ??
                attention.map { "local:\(turnID):\($0.rawValue)" })
    }

    /// A fresh snapshot must still contain exactly this question on this turn.
    /// The only write is a single turn-bound user reply after an explicit click.
    static func answer(_ rpc: CodexLocalRPC, request: CodexInteraction, answers: [String: String]) throws -> Bool {
        guard request.local, !request.isApproval, request.method == "thread-follower-steer-turn",
              request.presentation.accepts(answers: answers), request.expiresAt > ProcessInfo.processInfo.systemUptime,
              let reply = request.response(action: nil, answers: answers),
              let input = reply.params["input"], let message = reply.params["clientUserMessageId"] else { return false }
        let (_, state) = try snapshot(rpc, id: request.sessionID, turnID: request.turnID)
        guard state.requests(sessionID: request.sessionID).contains(where: {
            $0.id == request.id && $0.questions == request.questions && $0.method == request.method
        }), request.expiresAt > ProcessInfo.processInfo.systemUptime else { return false }
        let result = try rpc.call("turn/steer", ["threadId": request.sessionID, "expectedTurnId": request.turnID,
                                                "input": input, "clientUserMessageId": message])
        guard result["turnId"] as? String == request.turnID else { return false }
        for delay in [0.1, 0.3, 0.6, 1.0] {
            Thread.sleep(forTimeInterval: delay)
            let (_, updated) = try snapshot(rpc, id: request.sessionID, turnID: request.turnID)
            if updated.confirmsAsyncAnswer(request) { return true }
        }
        return false
    }
}

/// Confined to the rollout observer queue. Socket work never blocks the
/// scanner or the UI. Only changes are published back to the app.
final class CodexLocalMonitor {
    private let queue: DispatchQueue
    private let publish: ([String: CodexLocalSession], Bool) -> Void
    private var lastHints: [String: CodexLocalHint] = [:]
    private var sessions: [String: CodexLocalSession] = [:]
    private var sent = Set<String>()
    private var nextPoll = Date.distantPast
    private var busy = false
    private var initial = true

    init(queue: DispatchQueue, publish: @escaping ([String: CodexLocalSession], Bool) -> Void) {
        self.queue = queue
        self.publish = publish
    }

    func poll(_ candidates: [CodexLocalHint]) {
        guard !busy else { return }
        let hints = Dictionary(candidates.map { ($0.sessionID, $0) }, uniquingKeysWith: { first, _ in first })
        guard hints != lastHints || Date() >= nextPoll else { return }
        guard !hints.isEmpty else {
            initial = false
            lastHints = [:]
            if !sessions.isEmpty { sessions = [:]; publish([:], false) }
            return
        }
        busy = true
        let previous = sessions, oldHints = lastHints
        lastHints = hints
        DispatchQueue.global(qos: .utility).async { [weak self, queue] in
            var snapshots: [String: CodexLocalSession] = [:]
            if let rpc = try? CodexLocalClient(),
               let loaded = try? rpc.call("thread/loaded/list", ["limit": 256])["data"] as? [String] {
                for id in loaded {
                    guard let hint = hints[id] else { continue }
                    do {
                        snapshots[id] = try CodexLocalSessions.read(rpc, hint: hint, previous: previous[id],
                            reuseQuestions: oldHints[id] == hint)
                    } catch {
                        snapshots[id] = CodexLocalSessions.observedQuestion(hint, previous: previous[id])
                    }
                }
            } else {
                for (id, hint) in hints {
                    snapshots[id] = CodexLocalSessions.observedQuestion(hint, previous: previous[id])
                }
            }
            queue.async { [weak self, snapshots] in
                guard let self else { return }
                self.busy = false
                self.nextPoll = Date().addingTimeInterval(snapshots.isEmpty ? 20 : 5)
                if snapshots != self.sessions {
                    self.sessions = snapshots
                    self.publish(snapshots, self.initial)
                }
                self.initial = false
            }
        }
    }

    func answer(_ request: CodexInteraction, answers: [String: String], completion: @escaping (Bool) -> Void) {
        guard sessions[request.sessionID]?.requests.contains(request) == true, sent.count < 4096,
              sent.insert(request.id).inserted else { completion(false); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let verified = try? CodexLocalSessions.answer(CodexLocalClient(timeout: 8), request: request, answers: answers)
            completion(verified == true)
        }
    }
}
