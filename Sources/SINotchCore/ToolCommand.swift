import Foundation

/// Display labels only. Never return a command fragment, path or argument.
public enum ToolCommand {
    // Keep the longer labels first and in sync with scripts/adapters/codex-hook.py.
    private static let labels = [
        "swift test", "swift build", "swift run", "git diff", "git status", "git log", "git show",
        "npm test", "npm run build", "swift", "git", "npm", "rg", "grep", "cat", "ls", "find",
        "sed", "head", "tail", "python", "python3", "node", "pytest", "make", "xcodebuild",
        "scripts/test.sh", "scripts/build-app.sh"
    ]

    public static func label(_ command: String?) -> String? {
        guard let command, command.utf8.count <= 16_384 else { return nil }
        var text = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if let shell = text.range(of: #"^(?:/bin/)?(?:zsh|bash|sh)[ \t]+-l?c[ \t]+"#, options: .regularExpression) {
            text.removeSubrange(shell)
            if let quote = text.first, quote == "'" || quote == "\"" {
                guard text.count > 1, text.last == quote else { return nil }
                text = String(text.dropFirst().dropLast())
            }
        }
        let prefix = #"^[ \t]*(?:(?:/usr/bin/)?env[ \t]+)?(?:[A-Za-z_][A-Za-z0-9_]*=[A-Za-z0-9_./:@+,-]*[ \t]+)*(?:/usr/bin/|/bin/|/opt/homebrew/bin/|\./(?=scripts/))?"#
        let body = text.replacingOccurrences(of: prefix, with: "", options: .regularExpression)
        let words = body.split(maxSplits: 3, whereSeparator: { $0.isWhitespace })
        return labels.first { words.starts(with: $0.split(separator: " ")) }
    }
}
