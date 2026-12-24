import Foundation
import SINotchCore

/// Portable, bounded pixel data only. Imported files have no paths, commands or external resources.
struct CustomCompanion: Codable, Equatable {
    var name: String
    let colors: [String: String]
    let frames: [String: [[String]]]
    static let maxBytes = 96 * 1024
    enum Problem: Error { case invalid, full, storage }

    static func read(_ url: URL) throws -> Self {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let size = info.fileSize, size <= maxBytes else { throw Problem.invalid }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try parse(file.read(upToCount: maxBytes + 1) ?? Data())
    }

    static func parse(_ data: Data) throws -> Self {
        guard data.count <= maxBytes, let value = try? JSONDecoder().decode(Self.self, from: data) else { throw Problem.invalid }
        return try value.validated()
    }

    func validated() throws -> Self {
        let alphabet = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".utf8)
        let digits = Set("0123456789abcdefABCDEF".utf8)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 36, trimmed.utf8.count <= 160,
              trimmed.rangeOfCharacter(from: .controlCharacters) == nil,
              (1...24).contains(colors.count), frames["idle"] != nil, frames["working"] != nil else { throw Problem.invalid }
        for (key, value) in colors {
            guard key.utf8.count == 1, alphabet.isSuperset(of: key.utf8),
                  value.utf8.count == 7, value.first == "#", digits.isSuperset(of: value.utf8.dropFirst()) else { throw Problem.invalid }
        }
        let allowed = Set(colors.keys.joined().utf8).union(".*".utf8)
        for (key, poses) in frames {
            guard let status = AgentStatus(rawValue: key) else { throw Problem.invalid }
            let limit = status == .working ? 4 : status == .idle ? 2 : 1
            guard (1...limit).contains(poses.count) else { throw Problem.invalid }
            for pose in poses {
                guard pose.count == 20, pose.allSatisfy({ $0.utf8.count == 20 && allowed.isSuperset(of: $0.utf8) }),
                      pose.contains(where: { row in row.contains(where: { $0 != "." }) }) else { throw Problem.invalid }
            }
        }
        return Self(name: trimmed, colors: colors, frames: frames)
    }

    func exported() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(validated())
    }

    func sprite(status: AgentStatus, time: TimeInterval, greeting: Bool, reduceMotion: Bool) -> PixelCompanion {
        let state = greeting && !reduceMotion ? AgentStatus.completed : status
        let fallback = state == .approval ? "waiting" : "idle"
        let poses = frames[state.rawValue] ?? frames[fallback] ?? frames["idle"] ?? []
        var sprite = PixelCompanion()
        guard !poses.isEmpty else { return sprite }
        let clock = time.isFinite ? max(0, time) : 0
        var index = 0
        if !reduceMotion && state == .working {
            index = Int(clock.truncatingRemainder(dividingBy: 2) * 6) % poses.count
        } else if !reduceMotion && state == .idle && poses.count > 1 && clock.truncatingRemainder(dividingBy: 5.6) > 5.43 {
            index = 1
        }
        for (y, row) in poses[index].enumerated() { sprite.stamp(row, x: 0, y: y) }
        return sprite
    }

    static func brief(_ idea: String) -> String {
        """
        Design an original expressive pixel companion for si-notch. Character idea: \(idea.isEmpty ? "surprise me" : idea)
        Deliver a single downloadable UTF-8 JSON file (pet.json) with keys "name" (1–36 characters),
        "colors" (1–24 entries, each a single uppercase A–Z or digit mapped to a #RRGGBB string),
        and "frames" (object keyed by state). Each state is an ARRAY OF FRAMES. Each frame is an
        array of exactly 20 strings, each exactly 20 ASCII characters. Use . for transparency,
        * for a status-colored accent, and only defined color keys for other cells.
        Include idle (2 frames: relaxed and blinking), working (4 seamless typing poses at 6 fps),
        waiting, approval, completed, failed and ended (1 frame each). Use a readable silhouette,
        one transparent cell of margin, expressive eyes, highlights, distinct paws, and a clear
        gesture per state against black. Keep the desk, head and ears anchored. Alternate paws
        on small arcs, one cell per step. Ease tail tips and check the wrap to the first frame.
        Validate row lengths, palette and frame counts programmatically, inspect a nearest-neighbor
        preview at actual size, and fix clipping before delivery. No scripts or external assets in JSON.
        """
    }
}

@MainActor
final class CustomCompanionLibrary: ObservableObject {
    static let shared = CustomCompanionLibrary(file: HistoryController.defaultDirectory.deletingLastPathComponent()
        .appendingPathComponent("Companions/library.json"))
    struct Entry: Identifiable, Codable, Equatable {
        let id: UUID
        let pet: CustomCompanion
        var selection: String { "custom:" + id.uuidString }
    }
    @Published private(set) var entries: [Entry] = []
    private(set) var loadFailed = false
    private let file: URL

    init(file: URL) {
        self.file = file
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size <= 24 * CustomCompanion.maxBytes else { throw CustomCompanion.Problem.storage }
            let saved = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: file))
            guard saved.count <= 24, Set(saved.map(\.id)).count == saved.count else { throw CustomCompanion.Problem.storage }
            entries = try saved.map { Entry(id: $0.id, pet: try $0.pet.validated()) }
        } catch { loadFailed = true }
    }

    func selected(_ key: String) -> Entry? { entries.first { $0.selection == key } }

    @discardableResult
    func save(_ pet: CustomCompanion, replacing id: UUID? = nil) throws -> Entry {
        let entry = Entry(id: id ?? UUID(), pet: try pet.validated())
        var next = entries
        if let id {
            guard let index = next.firstIndex(where: { $0.id == id }) else { throw CustomCompanion.Problem.invalid }
            next[index] = entry
        } else {
            guard next.count < 24 else { throw CustomCompanion.Problem.full }
            next.append(entry)
        }
        try persist(next)
        return entry
    }

    func remove(_ id: UUID) throws {
        try persist(entries.filter { $0.id != id })
    }

    private func persist(_ next: [Entry]) throws {
        guard !loadFailed else { throw CustomCompanion.Problem.storage }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(to: file, options: .atomic)
        entries = next
    }
}
