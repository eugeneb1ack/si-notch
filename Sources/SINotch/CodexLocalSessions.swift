import Foundation
import SINotchCore
import SINotchTransport

/// Only IDs and times from already admitted rollouts. An accepted async tool
/// call stays open even while the agent continues using other tools.
struct CodexQuestionHints: Equatable {
    private struct Call: Equatable {
        let started: Date
        var remaining: Set<Int>
        var answered = Set<String>()
        var accepted = false
        var replied = false
    }
    private var calls: [String: Call] = [:]
    var accepted: [String: Date] {
        calls.compactMapValues { $0.accepted ? $0.started : nil }
    }
    var partialAnswers: Set<String> {
        Set(calls.values.filter(\.accepted).flatMap(\.answered))
    }

    /// Returns true for structured replies, which must stay out of history.
    mutating func observe(_ item: [String: Any], at date: Date) -> Bool {
        let call = item["call_id"] as? String
        let type = item["type"] as? String
        switch type {
        case "function_call", "custom_tool_call":
            guard let call, !call.isEmpty, call.utf8.count <= 160, calls[call] == nil,
                  let name = item["name"] as? String, !name.isEmpty else { break }
            // A new call after a free reply shows the agent has moved on.
            // An output from an earlier background call does not.
            retireReplied()
            guard type == "function_call", name == "request_user_input_async", calls.count < 32 else { break }
            var count = 1
            if let arguments = item["arguments"] as? String, arguments.utf8.count <= AgentEvent.maximumPayloadBytes,
               let body = try? JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String: Any],
               let questions = body["questions"] as? [Any], (1...16).contains(questions.count) {
                count = questions.count
            }
            calls[call] = Call(started: date, remaining: Set(0..<count))
        case "function_call_output":
            guard let call, calls[call]?.accepted == false else { break }
            guard let output = item["output"] as? String, output.utf8.count < 4096,
                  let result = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any],
                  result["accepted"] as? Bool == true else {
                calls[call] = nil
                break
            }
            calls[call]?.accepted = true
        case "message":
            if item["role"] as? String == "user" {
                let blocks = item["content"] as? [[String: Any]] ?? []
                let answers = blocks.compactMap { CodexDesktopState.replyQuestionIDs($0["text"] as? String ?? "") }.flatMap { $0 }
                if !answers.isEmpty {
                    resolve(answers)
                    return true
                }
                notePlainReply()
            } else if item["role"] as? String == "assistant", item["phase"] as? String != "analysis" {
                retireReplied()
            }
        default: break
        }
        return false
    }

    mutating func notePlainReply() {
        for (id, call) in calls where call.accepted { calls[id]?.replied = true }
    }

    private mutating func retireReplied() {
        for (id, call) in calls where call.replied { calls[id] = nil }
    }

    /// Both rollout streams can report the same receipt, even before the
    /// matching tool output. Retire each question index at most once.
    mutating func resolve(_ answers: [String]) {
        for key in answers {
            guard let parts = try? JSONSerialization.jsonObject(with: Data(key.utf8)) as? [Any],
                  parts.count == 3, parts[0] as? String == "request_user_input_async",
                  let id = parts[1] as? String, let index = parts[2] as? Int,
                  CFGetTypeID(parts[2] as AnyObject) != CFBooleanGetTypeID(),
                  calls[id]?.remaining.remove(index) != nil else { continue }
            if calls[id]?.remaining.isEmpty == true { calls[id] = nil }
            else { calls[id]?.answered.insert(key) }
        }
    }
}

struct CodexLocalHint: Equatable {
    let sessionID: String
    let turnID: String?
    let questions: [String: Date]
    var partialAnswers: Set<String> = []
}

private extension CodexInteraction {
    var asyncCallID: String? {
        guard let question = questions.first,
              let key = try? JSONSerialization.jsonObject(with: Data(question.id.utf8)) as? [Any],
              key.count == 3, key[0] as? String == "request_user_input_async" else { return nil }
        return key[1] as? String
    }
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
    var fallbackCall: String? = nil

    // IDs are fingerprints of the thread, turn, message and pending questions.
    // A delayed read can still contain a reply the daemon just confirmed.
    func excludingAnswered(_ ids: Set<String>, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Self {
        let remaining = requests.filter { !ids.contains($0.id) && $0.expiresAt > now }
        guard remaining.count != requests.count || attentionID.map(ids.contains) == true else { return self }
        let next = remaining.first
        let approval = attention == .approvalRequested
        return Self(id: id, turn: turn, model: model, effort: effort, title: title, path: path, requests: remaining,
            attention: approval ? .approvalRequested : next == nil ? nil : .waiting,
            attentionID: next?.id ?? (approval ? "local:\(turn):approvalRequested" : nil))
    }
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
    private enum TurnError: Error { case inactive }

    /// A confirmed call in the active rollout can be shown even if the
    /// daemon is unreachable. It never grants a reply capability on its own.
    static func observedQuestion(_ hint: CodexLocalHint, previous: CodexLocalSession?) -> CodexLocalSession? {
        guard let turn = hint.turnID, let call = hint.questions.filter({ Date().timeIntervalSince($0.value) < 300 })
            .min(by: { $0.value < $1.value })?.key else { return nil }
        let source = previous?.turn == turn ? previous : nil
        let matching = source?.requests.first { $0.asyncCallID == call }
        let identity = source?.fallbackCall == call ? source?.attentionID : matching?.id
        return CodexLocalSession(id: hint.sessionID, turn: turn, model: source?.model, effort: source?.effort,
            title: source?.title, path: source?.path, requests: [], attention: .waiting,
            attentionID: identity ?? "async:" + call, fallbackCall: call)
    }

    private static func latest(_ rpc: CodexLocalRPC, id: String, full: Bool) throws -> [String: Any] {
        let page = try rpc.call("thread/turns/list", ["threadId": id, "limit": 1, "sortDirection": "desc",
                                                     "itemsView": full ? "full" : "summary"])
        guard let turns = page["data"] as? [[String: Any]] else { throw IPCError.invalidMessage }
        guard let turn = turns.first, turn["status"] as? String == "inProgress" else { throw TurnError.inactive }
        guard let turnID = turn["id"] as? String, UUID(uuidString: turnID) != nil else { throw IPCError.invalidMessage }
        return turn
    }

    static func snapshot(_ rpc: CodexLocalRPC, id: String, turnID: String? = nil) throws -> (String, CodexInteractionState) {
        let turn = try latest(rpc, id: id, full: true)
        guard let current = turn["id"] as? String, turnID == nil || turnID == current else { throw TurnError.inactive }
        guard let items = turn["items"] as? [[String: Any]] else { throw IPCError.invalidMessage }
        // Project only question metadata and reply identities. In particular,
        // command output and reasoning items never enter the interaction state.
        let relevant = items.compactMap { item -> [String: Any]? in
            guard let type = item["type"] as? String else { return nil }
            if CodexDesktopState.isToolStart(item) { return ["type": type] }
            return ["userMessage", "steeringUserMessage", "agentMessage"].contains(type) ? item : nil
        }
        var state = CodexInteractionState()
        guard state.apply(["type": "snapshot", "revision": 1, "conversationState": ["id": id,
            "turns": [["turnId": current, "status": "inProgress", "items": relevant]]]]) else { throw IPCError.invalidMessage }
        return (current, state)
    }

    static func read(_ rpc: CodexLocalRPC, hint: CodexLocalHint, previous: CodexLocalSession?,
                     now: Date = Date(), uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) throws -> CodexLocalSession? {
        let id = hint.sessionID
        let result = try rpc.call("thread/read", ["threadId": id, "includeTurns": false])
        guard let thread = result["thread"] as? [String: Any], thread["id"] as? String == id,
              let status = thread["status"] as? [String: Any], status["type"] as? String == "active",
              CodexServiceSessionFilter.nativeClassification(source: thread["source"], threadSource: thread["threadSource"]) != true else { return nil }
        let flags = status["activeFlags"] as? [String] ?? []
        var turnID = hint.turnID
        var requests: [CodexInteraction] = []
        if !hint.questions.isEmpty {
            // A reply can reach the runtime before the rollout. Only reuse
            // deadlines, never a previous list of unanswered questions.
            let state: CodexInteractionState
            do { (turnID, state) = try snapshot(rpc, id: id, turnID: turnID) }
            catch TurnError.inactive { return nil }
            for var request in state.requests(sessionID: id, knownAnswers: hint.partialAnswers) where !request.isApproval {
                guard let call = request.asyncCallID, let stamp = hint.questions[call],
                      now.timeIntervalSince(stamp) >= -1 else { continue }
                // Uptime pauses during sleep. Honor the earlier wall-clock limit on wake
                // without changing request identity for minor clock drift.
                let deadline = uptime + 300 - max(0, now.timeIntervalSince(stamp))
                let original = previous?.requests.first(where: { $0.id == request.id })?.expiresAt ?? deadline
                request.expiresAt = original - deadline > 1 ? deadline : original
                request.local = true
                requests.append(request)
            }
        } else if turnID == nil {
            do { turnID = try latest(rpc, id: id, full: false)["id"] as? String }
            catch TurnError.inactive { return nil }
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
    private static func submit(_ rpc: CodexLocalRPC, request: CodexInteraction, answers: [String: String]) throws -> Bool {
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
        return result["turnId"] as? String == request.turnID
    }

    static func answer(_ client: () throws -> CodexLocalRPC, request: CodexInteraction, answers: [String: String],
                       wait: (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) async throws -> Bool {
        guard try submit(client(), request: request, answers: answers) else { return false }
        // A turn acknowledgement can precede the accepted message by an entire
        // tool call. Each socket has its own absolute deadline. Reconnect only
        // for reads and never replay the write, even after a transport failure.
        var delay = 0.15
        var failures = 0
        while request.expiresAt > ProcessInfo.processInfo.systemUptime {
            try await wait(min(delay, max(0, request.expiresAt - ProcessInfo.processInfo.systemUptime)))
            guard request.expiresAt > ProcessInfo.processInfo.systemUptime else { return false }
            delay = min(5, delay * 2)
            do {
                let (_, updated) = try snapshot(client(), id: request.sessionID, turnID: request.turnID)
                if updated.confirmsAsyncAnswer(request) { return true }
                guard updated.requests(sessionID: request.sessionID).contains(where: { $0.id == request.id }) else { return false }
                failures = 0
            } catch TurnError.inactive {
                return false
            } catch {
                failures += 1
                if failures >= 3 { throw error }
            }
        }
        return false
    }
}

/// Confined to the rollout observer queue. Socket work never blocks the
/// scanner or the UI. Only changes are published back to the app.
final class CodexLocalMonitor {
    private let queue: DispatchQueue
    private let readClient: () throws -> CodexLocalRPC
    private let publish: ([String: CodexLocalSession], Bool) -> Void
    private var lastHints: [String: CodexLocalHint] = [:]
    private var sessions: [String: CodexLocalSession] = [:]
    private var sent = Set<String>()
    private var nextPoll = Date.distantPast
    private var busy = false
    private var queuedHints: [CodexLocalHint]?
    private var initial = true

    init(queue: DispatchQueue, readClient: @escaping () throws -> CodexLocalRPC = { try CodexLocalClient() },
         publish: @escaping ([String: CodexLocalSession], Bool) -> Void) {
        self.queue = queue
        self.readClient = readClient
        self.publish = publish
    }

    func poll(_ candidates: [CodexLocalHint]) {
        let hints = Dictionary(candidates.map { ($0.sessionID, $0) }, uniquingKeysWith: { first, _ in first })
        guard !busy else {
            queuedHints = hints == lastHints ? nil : candidates
            return
        }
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
        DispatchQueue.global(qos: .utility).async { [weak self, queue, readClient] in
            var snapshots: [String: CodexLocalSession] = [:]
            func fallback(_ hint: CodexLocalHint) -> CodexLocalSession? {
                let id = hint.sessionID
                // A connection failure is not evidence for reopening a
                // question already absent from a successful runtime read.
                guard oldHints[id] != hint || previous[id]?.attention != nil else { return nil }
                return CodexLocalSessions.observedQuestion(hint, previous: previous[id])
            }
            if let rpc = try? readClient(),
               let loaded = try? rpc.call("thread/loaded/list", ["limit": 256])["data"] as? [String] {
                for id in loaded {
                    guard let hint = hints[id] else { continue }
                    do {
                        snapshots[id] = try CodexLocalSessions.read(rpc, hint: hint, previous: previous[id])
                    } catch {
                        snapshots[id] = fallback(hint)
                    }
                }
            } else {
                for (id, hint) in hints {
                    snapshots[id] = fallback(hint)
                }
            }
            queue.async { [weak self, snapshots] in
                guard let self else { return }
                self.busy = false
                if let latest = self.queuedHints {
                    self.queuedHints = nil
                    self.lastHints = oldHints
                    self.nextPoll = .distantPast
                    self.poll(latest)
                    return
                }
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
        Task.detached(priority: .userInitiated) {
            let verified = try? await CodexLocalSessions.answer({ try CodexLocalClient(timeout: 8) },
                                                               request: request, answers: answers)
            completion(verified == true)
        }
    }
}
