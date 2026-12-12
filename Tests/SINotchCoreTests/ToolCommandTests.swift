import XCTest
import SINotchCore

final class ToolCommandTests: XCTestCase {
    func testOnlyKnownLabelsSurviveArgumentsAndSimpleWrappers() {
        let examples = [
            "swift test --filter PrivateTests": "swift test",
            "swift build -c release": "swift build",
            "git status --short": "git status",
            "/bin/zsh -lc 'git diff -- /private/file'": "git diff",
            "/bin/bash -c \"env TOKEN=PRIVATE /usr/bin/git log -1\"": "git log",
            "TOKEN=PRIVATE /opt/homebrew/bin/rg password /private": "rg",
            "cat /private/file | head": "cat",
            "ls -al": "ls",
            "python3 -c 'PRIVATE'": "python3",
            "npm run build -- PRIVATE": "npm run build",
            "npm test": "npm test",
            "./scripts/test.sh": "scripts/test.sh",
            "scripts/build-app.sh release": "scripts/build-app.sh",
            "xcodebuild -project PRIVATE": "xcodebuild",
            "git PRIVATE": "git"
        ]
        for (command, expected) in examples {
            XCTAssertEqual(ToolCommand.label(command), expected)
            XCTAssertEqual(ToolCommand.label(expected), expected)
        }
    }

    func testUnknownProgramsAndInvalidCommandsHaveNoLabel() {
        XCTAssertNil(ToolCommand.label(nil))
        for command in ["", "  ", "PRIVATE git diff", "/private/git diff", "git-private", "rg=PRIVATE",
                        "echo PRIVATE && swift build", "/bin/zsh -lc 'git diff", "cat " + String(repeating: "x", count: 16_384)] {
            XCTAssertNil(ToolCommand.label(command))
        }
    }
}
