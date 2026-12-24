import Foundation

/// Recognize only the known Codex envelope at the start of a large line. Never search
/// inside user text or base64 for keys. An unfamiliar layout retains the normal limits.
enum CodexRecordHeader {
    case output
    case tool(thread: String, turn: String, kind: String, id: String)

    private static let prefix = #"^\s*\{\s*(?:"timestamp"\s*:\s*"[0-9T:Z.+-]+"\s*,\s*)?(?:"ordinal"\s*:\s*\d+\s*,\s*)?"type"\s*:\s*"#
    // The token journal and item_completed events carry the counts. Messages may embed full images.
    private static let outputPattern = try! NSRegularExpression(pattern: prefix + #""response_item"\s*,\s*"payload"\s*:\s*\{\s*"type"\s*:\s*"(?:function_call_output|custom_tool_call_output|message)""#)
    // Compaction repeats earlier messages and attachments, never new usage or calls.
    private static let compactedPattern = try! NSRegularExpression(pattern: prefix + #""compacted"\s*,\s*"payload"\s*:\s*\{\s*"message"\s*:\s*""#)
    private static let toolPattern = try! NSRegularExpression(pattern: prefix +
        #""event_msg"\s*,\s*"payload"\s*:\s*\{\s*"type"\s*:\s*"item_completed"\s*,\s*"# +
        #""thread_id"\s*:\s*"([A-Za-z0-9_.:-]{1,512})"\s*,\s*"turn_id"\s*:\s*"([A-Za-z0-9_.:-]{1,512})"\s*,\s*"# +
        #""item"\s*:\s*\{\s*"type"\s*:\s*"Extension"\s*,\s*"kind"\s*:\s*"([A-Za-z0-9_.:-]{1,128})"\s*,\s*"id"\s*:\s*"([A-Za-z0-9_.:-]{1,512})""#)

    static func parse(_ line: Data) -> Self? {
        let text = String(decoding: line.prefix(4096), as: UTF8.self)
        let range = NSRange(text.startIndex..., in: text)
        if outputPattern.firstMatch(in: text, range: range) != nil ||
            compactedPattern.firstMatch(in: text, range: range) != nil { return .output }
        guard let match = toolPattern.firstMatch(in: text, range: range) else { return nil }
        let fields = text as NSString
        func value(_ index: Int) -> String { fields.substring(with: match.range(at: index)) }
        return .tool(thread: value(1), turn: value(2), kind: value(3), id: value(4))
    }
}
