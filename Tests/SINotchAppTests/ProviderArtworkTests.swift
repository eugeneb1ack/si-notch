import XCTest
@testable import SINotch

final class ProviderArtworkTests: XCTestCase {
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
    }
}
