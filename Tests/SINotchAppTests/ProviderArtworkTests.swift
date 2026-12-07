import AppKit
import XCTest
@testable import SINotch

final class ProviderArtworkTests: XCTestCase {
    func testBadgeResolvesAliasesAndNeutralFallback() {
        for (provider, expected) in [("codex", "codex"), ("hermes-agent", "hermes"),
                                     ("pi-coding-agent", "pi"), ("Claude_Code", "claude"), ("work", "work"),
                                     ("codex-compatible", "custom"), ("", "custom")] {
            XCTAssertEqual(ProviderArtwork.badgeID(for: provider), expected)
        }
        XCTAssertEqual(ProviderStyle(provider: ProviderArtwork.badgeID(for: "unrecognized")).symbol,
                       ProviderStyle(provider: "custom").symbol)
    }

    @MainActor
    func testLocalExtensionUsesOnlyExactOfficialProductAndPNG() throws {
        try withArtworkFixture { roots in
            _ = try artworkExtension(in: roots, folder: "community.claude-code-10.1.0",
                                     publisher: "community", name: "claude-code")
            _ = try artworkExtension(in: roots, folder: "anthropic.claude-code-9.0.0",
                                     publisher: "anthropic", name: "unrelated-agent")
            let claude = try artworkExtension(in: roots, folder: "anthropic.claude-code-2.1.999-darwin-arm64",
                                     publisher: "Anthropic", name: "claude-code", icon: "resources/claude-logo.png")
            let gemini = try artworkExtension(in: roots, folder: "google.gemini-cli-vscode-ide-companion-0.20.0",
                                     publisher: "Google", name: "gemini-cli-vscode-ide-companion")
            let claudeSource = try XCTUnwrap(LocalProviderExtension.forProvider("claude"))
            let geminiSource = try XCTUnwrap(LocalProviderExtension.forProvider("gemini"))
            XCTAssertEqual(claudeSource.iconURL(in: [roots]), claude)
            XCTAssertEqual(geminiSource.iconURL(in: [roots]), gemini)
            XCTAssertNotNil(claudeSource.icon(in: [roots]))
            XCTAssertNotNil(geminiSource.icon(in: [roots]))
            XCTAssertNil(LocalProviderExtension.forProvider("cursor"))
            XCTAssertNil(LocalProviderExtension.forProvider("custom"))
        }
    }

    func testExtensionIconCannotEscapeItsInstallationDirectory() throws {
        try withArtworkFixture { root in
            let source = try XCTUnwrap(LocalProviderExtension.forProvider("claude"))
            let outside = try artworkExtension(in: root, folder: "community.claude-code-9.0.0",
                                                publisher: "community", name: "claude-code")
            for (index, icon) in ["../elsewhere.png", "https://example.test/remote.png", "/tmp/unrelated.png",
                                  "icons/vendor.svg", "assets/icon.png"].enumerated() {
                _ = try artworkExtension(in: root, folder: "anthropic.claude-code-2.0.\(index)",
                                            publisher: "anthropic", name: "claude-code", icon: icon,
                                            writeImage: icon == "assets/icon.png")
            }
            let inside = try artworkExtension(in: root, folder: "anthropic.claude-code-3.0.0",
                                               publisher: "anthropic", name: "claude-code",
                                               icon: "resources/claude-logo.png", writeImage: false)
            try FileManager.default.createDirectory(at: inside.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: inside, withDestinationURL: outside)
            XCTAssertNil(source.iconURL(in: [root]))
        }
    }

    private func withArtworkFixture(_ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir.resolvingSymlinksInPath())
    }

    private func artworkExtension(in root: URL, folder: String, publisher: String, name: String,
                                  icon: String = "assets/icon.png", writeImage: Bool = true) throws -> URL {
        let location = root.appendingPathComponent(folder, isDirectory: true)
        let iconURL = location.appendingPathComponent(icon)
        try FileManager.default.createDirectory(at: location.appendingPathComponent("assets", isDirectory: true),
                                                withIntermediateDirectories: true)
        let manifest = try JSONSerialization.data(withJSONObject: ["publisher": publisher, "name": name, "icon": icon])
        try manifest.write(to: location.appendingPathComponent("package.json"))
        if writeImage {
            try FileManager.default.createDirectory(at: iconURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 4, bitsPerPixel: 32))
            bitmap.setColor(.systemOrange, atX: 0, y: 0)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: iconURL)
        }
        return iconURL
    }

    @MainActor func testOfficialArtworkLoadsInBothAppearancesAndUntrustedProvidersStayLocal() {
        for id in ["pi", "hermes", "opencode", "copilot"] {
            for light in [false, true] {
                XCTAssertNotNil(ProviderArtwork.image(for: id, light: light), "Missing bundled artwork: \(id)")
            }
        }
        XCTAssertEqual(ProviderArtwork.canonical(" Claude-Code "), "claude")
        XCTAssertEqual(ProviderArtwork.canonical("GitHub-Copilot"), "copilot")
        XCTAssertFalse(ProviderArtwork.bundleIdentifiers(for: "codex").isEmpty)
        XCTAssertTrue(ProviderArtwork.bundleIdentifiers(for: "https://untrusted.example").isEmpty)
        XCTAssertNil(ProviderArtwork.image(for: "https://untrusted.example", light: false))
        XCTAssertNil(ProviderArtwork.bundleIdentifiers(for: "claude").first, "Claude Desktop must not stand in for Claude Code")
        for (id, fallback) in [("codex", "CX"), ("claude", "CC"), ("gemini", "G"), ("cursor", "CU")] {
            XCTAssertNil(ProviderArtwork.bundledName(for: id, light: false))
            XCTAssertEqual(ProviderArtwork.fallbackInitials(for: id), fallback)
        }
    }
}
