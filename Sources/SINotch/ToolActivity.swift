import Foundation
import SINotchCore

/// A compact description shared by the current action and the activity log.
/// The command, if known, is a fixed display label. Never render arguments.
struct ToolActivity: Equatable {
    let name: String
    let command: String?
    let actionKey: String
    let symbol: String
    let detail: String

    var action: String { L10n.tr(actionKey) }
    var label: String { action + " · " + detail }
    var explanation: String { detail == name ? label : label + "  (\(name))" }

    init?(_ raw: String?, command: String? = nil) {
        guard let raw, !raw.isEmpty, raw.utf8.count <= 256,
              raw.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                  (97...122).contains($0) || [45, 46, 58, 95].contains($0) }),
              let name = SessionSnippet.text(raw, limit: 160), name == raw else { return nil }
        self.name = name
        let components = name.components(separatedBy: "__")
        let mcp = components.first == "mcp" && components.count >= 3
        let short = mcp ? components.last! : String(name.split(separator: ".").last ?? "")
        let key = short.lowercased()
        let shell = ["bash", "shell", "terminal", "exec_command", "shell_command", "run_command"].contains(key)
        self.command = shell ? ToolCommand.label(command) : nil
        let description: (String, String)
        if shell {
            detail = self.command ?? (key == "bash" ? "Bash" : key == "shell" ? "Shell" : "Terminal")
            switch self.command {
            case "swift test", "npm test", "pytest", "scripts/test.sh": description = ("tool.tests", "testtube.2")
            case "swift build", "npm run build", "scripts/build-app.sh": description = ("tool.build", "hammer")
            case "git status", "git diff": description = ("tool.changes", "doc.text.magnifyingglass")
            case "git log", "git show": description = ("tool.history", "clock.arrow.circlepath")
            case "rg", "grep", "find": description = ("tool.search", "magnifyingglass")
            case "cat", "head", "tail": description = ("tool.read", "doc.text")
            case "ls": description = ("tool.list", "folder")
            default: description = ("tool.command", "terminal")
            }
        } else {
            let source = mcp ? components[1].replacingOccurrences(of: "_", with: " ") : ""
            let function = short.replacingOccurrences(of: "_", with: " ")
            if key == "js" && source == "cua repl" { detail = "CUA · JS" }
            else { detail = mcp ? source + " · " + function : short.isEmpty ? name : short }
            switch key {
            case "apply_patch", "edit", "edit_file", "multiedit", "write", "write_file", "replace":
                description = ("tool.edit", "square.and.pencil")
            case "read", "read_file", "readfile", "view_image": description = ("tool.read", "doc.text")
            case "list_dir", "list_directory", "ls": description = ("tool.list", "folder")
            case "grep", "glob", "find", "search", "grep_search", "search_files":
                description = ("tool.search", "magnifyingglass")
            case "web_search", "websearch", "web_search_preview": description = ("tool.web", "magnifyingglass")
            case "webfetch", "web_fetch", "fetch", "open_url": description = ("tool.page", "globe")
            case "spawn_agent", "delegate", "followup_task", "task", "agent", "send_message":
                description = ("tool.agent", "person.2")
            case "wait", "wait_agent", "write_stdin": description = ("tool.wait", "hourglass")
            case "todowrite", "update_plan": description = ("tool.plan", "checklist")
            case "image_generation", "imagegen": description = ("tool.image", "photo")
            case "js" where source == "cua repl": description = ("tool.interface", "cursorarrow.click")
            case "exec", "js", "codemode", "run_script": description = ("tool.script", "chevron.left.forwardslash.chevron.right")
            default: description = ("tool.other", "wrench.and.screwdriver")
            }
        }
        (actionKey, symbol) = description
    }
}
