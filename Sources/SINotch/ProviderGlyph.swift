import AppKit
import SwiftUI

/// Provider identity is independent of runtime status and never requires network access.
struct ProviderGlyph: View {
    let provider: String
    var size: CGFloat = 13
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let id = ProviderArtwork.canonical(provider)
        let style = ProviderStyle(provider: id)
        Group {
            if let artwork = ProviderArtwork.image(for: id, light: scheme == .light) {
                Image(nsImage: artwork)
                    .renderingMode(id == "copilot" ? .template : .original)
                    .resizable().interpolation(.high).scaledToFit()
                    .foregroundStyle(style.color)
            } else if ["codex", "claude", "gemini", "cursor"].contains(id) {
                fallbackMark(id, tint: style.color)
            } else {
                Image(systemName: style.symbol)
                    .font(.system(size: size * 0.83, weight: .semibold))
                    .foregroundStyle(style.color)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func fallbackMark(_ id: String, tint: Color) -> some View {
        Canvas { context, canvas in
            let s = canvas.width / 20
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x*s, y: y*s) }
            func line(_ points: [CGPoint], width: CGFloat = 1.5) {
                var path = Path()
                guard let first = points.first else { return }
                path.move(to: first)
                for next in points.dropFirst() { path.addLine(to: next) }
                context.stroke(path, with: .color(tint),
                               style: StrokeStyle(lineWidth: width*s, lineCap: .round, lineJoin: .round))
            }
            func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
                context.fill(Path(ellipseIn: CGRect(x: (x-radius)*s, y: (y-radius)*s, width: 2*radius*s, height: 2*radius*s)), with: .color(tint))
            }

            switch id {
            case "codex":
                let panel = Path(roundedRect: CGRect(x: 2.2*s, y: 3.5*s, width: 15.6*s, height: 13*s), cornerRadius: 3*s)
                context.stroke(panel, with: .color(tint), lineWidth: 1.4*s)
                line([point(5.8, 7.6), point(8.6, 10), point(5.8, 12.4)])
                line([point(10.5, 12.4), point(14.1, 12.4)])
            case "claude":
                // Three converging rays around an open center, not a product logo.
                for angle in [0.0, 2 * Double.pi / 3, 4 * Double.pi / 3] {
                    let w = CGFloat(cos(angle)), h = CGFloat(sin(angle))
                    line([point(10 + 3.1*w, 10 + 3.1*h), point(10 + 7.5*w, 10 + 7.5*h)], width: 2.1)
                }
                dot(10, 10, 1.4)
            case "gemini":
                let oval = Path(ellipseIn: CGRect(x: 2.3*s, y: 5.5*s, width: 15.4*s, height: 9*s))
                context.stroke(oval, with: .color(tint), lineWidth: 1.3*s)
                line([point(7, 8.1), point(9.4, 10), point(7, 11.9)], width: 1.35)
                dot(13.4, 10, 1.05); dot(15.4, 5.1, 1.55)
            default:
                line([point(5.2, 15.3), point(5.2, 4.7), point(15.2, 9.4), point(10.4, 10.6), point(8.2, 15.6), point(6.7, 11)], width: 1.5)
            }
        }
    }
}

/// The wider badge is shared by the session and cron headers. Unknown agents
/// get a neutral surface, not another provider's artwork or brand colors.
struct ProviderBadge: View {
    let provider: String

    var body: some View {
        let id = ProviderArtwork.badgeID(for: provider)
        ProviderGlyph(provider: id, size: 20)
            .frame(width: 30, height: 30)
            .background(ProviderStyle(provider: id).color.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
    }
}

@MainActor
enum ProviderArtwork {
    nonisolated static func canonical(_ provider: String) -> String {
        switch provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "claude-code", "claude_code": "claude"
        case "github-copilot", "github_copilot": "copilot"
        case "gemini-cli", "gemini_cli": "gemini"
        case "hermes-agent", "hermes_agent": "hermes"
        case "pi-coding-agent", "pi_coding_agent": "pi"
        case "open-code": "opencode"
        default: provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
    }

    nonisolated static func badgeID(for provider: String) -> String {
        let id = canonical(provider)
        return switch id {
        case "codex", "work", "pi", "claude", "opencode", "hermes", "gemini", "copilot", "cursor": id
        default: "custom"
        }
    }

    nonisolated static func bundleIdentifiers(for id: String) -> [String] {
        switch id {
        case "codex", "work": ["com.openai.codex"]
        case "cursor": ["com.todesktop.230313mzl4w4u92"]
        // Claude Desktop is not Claude Code, so do not silently substitute its mark.
        default: []
        }
    }

    nonisolated static func bundledName(for id: String, light: Bool) -> String? {
        switch id {
        case "hermes", "copilot", "pi": "provider-" + id
        case "opencode": "provider-" + id + (light ? "-light" : "-dark")
        default: nil
        }
    }

    private static let resources: Bundle = Bundle.main.url(forResource: "si-notch_SINotch", withExtension: "bundle")
        .flatMap(Bundle.init(url:)) ?? Bundle.module
    private static var local: [String: (until: Date, image: NSImage?)] = [:]
    private static var bundled: [String: NSImage] = [:]

    static func image(for id: String, light: Bool) -> NSImage? {
        if let name = bundledName(for: id, light: light) {
            if let image = bundled[name] { return image }
            if let url = resources.url(forResource: name, withExtension: "png"), let image = NSImage(contentsOf: url) {
                bundled[name] = image
                return image
            }
        }
        let ids = bundleIdentifiers(for: id)
        guard !ids.isEmpty else { return nil }
        let now = Date()
        if let hit = local[id], hit.until > now { return hit.image }
        let resolved = ids.lazy.compactMap { bundleID -> NSImage? in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
                  Bundle(url: url)?.bundleIdentifier == bundleID else { return nil }
            return NSWorkspace.shared.icon(forFile: url.path)
        }.first
        local[id] = (now.addingTimeInterval(120), resolved)
        return resolved
    }
}
