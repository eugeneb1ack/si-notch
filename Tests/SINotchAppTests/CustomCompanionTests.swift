import XCTest
import AppKit
import SINotchCore
@testable import SINotch

final class CustomCompanionTests: XCTestCase {
    private func pose(_ x: Int) -> [String] {
        var result = Array(repeating: String(repeating: ".", count: 20), count: 20)
        result[5] = String(repeating: ".", count: x) + "A*" + String(repeating: ".", count: 18 - x)
        return result
    }
    private var pet: CustomCompanion {
        CustomCompanion(name: "Luna", colors: ["A": "#DDEEFF"], frames: [
            "idle": [pose(4), pose(5)], "working": [pose(6), pose(7)], "waiting": [pose(8)]])
    }

    @MainActor
    func testRoundTripRenameReplaceDeleteAndFailurePreservesExistingLibrary() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("library.json")
        let library = CustomCompanionLibrary(file: file)
        let first = try library.save(pet)
        let other = try library.save(pet)
        var edited = try CustomCompanion.parse(first.pet.exported())
        edited.name = " Moon "
        let replaced = try library.save(edited, replacing: first.id)
        XCTAssertEqual(replaced.selection, first.selection)
        let reloaded = CustomCompanionLibrary(file: file)
        XCTAssertEqual(reloaded.selected(first.selection)?.pet.name, "Moon")
        let export = root.appendingPathComponent("pet.json")
        try replaced.pet.exported().write(to: export)
        XCTAssertEqual(try CustomCompanion.read(export), replaced.pet)
        try reloaded.remove(first.id)
        XCTAssertEqual(CustomCompanionLibrary(file: file).entries, [other])
        try Data("bad".utf8).write(to: file)
        let invalid = CustomCompanionLibrary(file: file)
        XCTAssertThrowsError(try invalid.save(pet))
        XCTAssertEqual(try Data(contentsOf: file), Data("bad".utf8))
    }

    @MainActor
    func testPreviewUsesCustomPaletteWorkingFramesAndMotionPreference() async throws {
        let pet = try self.pet.validated()
        func frame(_ status: AgentStatus, _ time: Double, paused: Bool = false) -> PixelCompanion {
            pet.sprite(status: status, time: time, greeting: false, reduceMotion: paused)
        }
        XCTAssertNotEqual(frame(.working, 0), frame(.working, 0.2))
        XCTAssertEqual(frame(.working, 0), frame(.working, 0.2, paused: true))
        XCTAssertEqual(frame(.waiting, 0), frame(.approval, 0))
        XCTAssertEqual(frame(.idle, 0), frame(.completed, 0))
        XCTAssertNotEqual(frame(.idle, 0), frame(.idle, 5.5))
        let sprite = frame(.idle, 0)
        let image = try XCTUnwrap(CompanionRaster.image(sprite: sprite, pose: .target(.idle), customColors: pet.colors))
        let data = try XCTUnwrap(image.dataProvider?.data) as Data
        let i = 4 * (20 * 5 + 4)
        XCTAssertEqual(Array(data[i..<(i + 4)]), [221, 238, 255, 255])
        XCTAssertFalse(image === CompanionRaster.image(sprite: sprite, pose: .target(.idle), customColors: ["A": "#AAAAAA"]))
    }

    @MainActor
    func testBundledExampleCoversEveryState() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let luna = try CustomCompanion.read(root.appendingPathComponent("docs/examples/companions/luna.json"))
        XCTAssertEqual(luna.frames.count, AgentStatus.allCases.count)
        XCTAssertEqual(luna.frames["working"]?.count, 4)
        let poses = try XCTUnwrap(luna.frames["working"])
        for pose in poses { XCTAssertEqual(pose.prefix(7), poses[0].prefix(7)) }
        XCTAssertEqual(try CustomCompanion.parse(luna.exported()), luna)
        // Optional contact sheets use the same backing pixels as the installed companion.
        guard let path = ProcessInfo.processInfo.environment["SI_NOTCH_SPRITE_EXPORT"] else { return }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        for step in 0..<8 {
            let time = (Double(step) + 0.1) / 6
            for style in CompanionStyle.allCases.map(Optional.some) + [nil] {
                let sprite = style.map { PixelCompanion.frame(style: $0, status: .working, time: time) }
                    ?? luna.sprite(status: .working, time: time, greeting: false, reduceMotion: false)
                let image = try XCTUnwrap(CompanionRaster.image(sprite: sprite, pose: .target(.working),
                    pixelsPerCell: 120 / sprite.dimension, customColors: style == nil ? luna.colors : nil))
                let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                try png.write(to: directory.appendingPathComponent("\(style?.rawValue ?? "luna")-\(step).png"))
            }
        }
    }

    func testRejectsOversizeUnknownSymbolsInvalidRowsAndEmptyFrames() throws {
        XCTAssertThrowsError(try CustomCompanion.parse(Data(count: CustomCompanion.maxBytes + 1)))
        var broken = pose(5)
        broken[0] = String(repeating: "Z", count: 20)
        for value in [[], [broken], [Array(pose(5).dropLast())], [Array(repeating: ".", count: 20)],
                      [Array(repeating: String(repeating: ".", count: 20), count: 20)], Array(repeating: pose(1), count: 5)] {
            let test = CustomCompanion(name: "Test", colors: pet.colors, frames: ["idle": [pose(5)], "working": value])
            XCTAssertThrowsError(try test.validated())
        }
        XCTAssertThrowsError(try CustomCompanion(name: "X", colors: ["A": "file://"], frames: pet.frames).validated())
        XCTAssertThrowsError(try CustomCompanion(name: "", colors: pet.colors, frames: pet.frames).validated())
    }
}
