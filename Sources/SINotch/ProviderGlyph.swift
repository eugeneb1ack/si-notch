import AppKit
import SwiftUI

/// Provider identity is independent of runtime status and never requires network access.
struct ProviderGlyph: View {
    let provider: String
    var size: CGFloat = 13
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let id = ProviderArtwork.badgeID(for: provider)
        let style = ProviderStyle(provider: id)
        Group {
            if let artwork = ProviderArtwork.image(for: id, light: scheme == .light) {
                Image(nsImage: artwork)
                    .renderingMode(artwork.isTemplate ? .template : .original)
                    .resizable().interpolation(.high).scaledToFit()
                    // The Pi source has a transparent border on all four sides.
                    .scaleEffect(id == "pi" ? 1.5 : 1)
                    .foregroundStyle(id == "copilot" ? style.color : (scheme == .light ? Color.black : .white))
            } else {
                Image(systemName: style.symbol)
                    .font(.system(size: size * 0.83, weight: .semibold))
                    .foregroundStyle(style.color)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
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
            .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
    }
}

@MainActor
enum ProviderArtwork {
    nonisolated static func canonical(_ provider: String) -> String {
        let id = provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return switch id {
        case "claude-code", "claude_code": "claude"
        case "github-copilot", "github_copilot": "copilot"
        case "gemini-cli", "gemini_cli": "gemini"
        case "hermes-agent", "hermes_agent": "hermes"
        case "pi-coding-agent", "pi_coding_agent": "pi"
        case "open-code": "opencode"
        default: id
        }
    }

    nonisolated static func badgeID(for provider: String) -> String {
        let id = canonical(provider)
        return switch id {
        case "codex", "work", "pi", "pi-roam", "claude", "opencode", "hermes", "gemini", "copilot", "cursor": id
        default: "custom"
        }
    }

    nonisolated static func bundleIdentifiers(for id: String) -> [String] {
        switch id {
        case "codex", "work": ["com.openai.codex"]
        case "pi-roam": [PiRoamSource.bundleID]
        case "cursor": ["com.todesktop.230313mzl4w4u92"]
        // No general Claude or Gemini application is substituted for the coding product.
        default: []
        }
    }

    nonisolated static func bundledName(for id: String, light: Bool) -> String? {
        switch id {
        case "codex", "claude", "pi", "pi-roam", "hermes", "gemini", "copilot", "cursor": "provider-" + id
        case "work": "provider-codex"
        case "opencode": "provider-" + id + (light ? "-light" : "-dark")
        default: nil
        }
    }

    static let resources: Bundle = Bundle.main.url(forResource: "si-notch_SINotch", withExtension: "bundle")
        .flatMap(Bundle.init(url:)) ?? Bundle.module
    private static var local: [String: (until: Date, image: NSImage?)] = [:]
    private static var bundled: [String: NSImage] = [:]

    static func image(for provider: String, light: Bool) -> NSImage? {
        let id = badgeID(for: provider)
        if let name = bundledName(for: id, light: light) {
            if let image = bundled[name] { return image }
            if let url = resources.url(forResource: name, withExtension: "png"), let image = NSImage(contentsOf: url) {
                image.isTemplate = id == "pi" || id == "copilot" || id == "cursor"
                bundled[name] = image
                return image
            }
        }
        let ids = bundleIdentifiers(for: id)
        let extensionProduct = LocalProviderExtension.forProvider(id)
        guard !ids.isEmpty || extensionProduct != nil else { return nil }
        let now = Date()
        if let hit = local[id], hit.until > now { return hit.image }
        let resolved = ids.lazy.compactMap { bundleID -> NSImage? in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
                  Bundle(url: url)?.bundleIdentifier == bundleID else { return nil }
            return NSWorkspace.shared.icon(forFile: url.path)
        }.first ?? extensionProduct?.icon()
        local[id] = (now.addingTimeInterval(120), resolved)
        return resolved
    }
}
