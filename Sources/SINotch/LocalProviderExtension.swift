import AppKit
import ImageIO

/// Reads only the icon packaged with an exact, locally installed coding-agent
/// extension. Session metadata supplies neither the extension ID nor a path.
struct LocalProviderExtension: Equatable {
    private struct Manifest: Decodable {
        let publisher: String
        let name: String
        let icon: String
    }

    let publisher: String
    let name: String
    private let iconPath: String

    static func forProvider(_ provider: String) -> Self? {
        switch provider {
        case "claude": .init(publisher: "anthropic", name: "claude-code", iconPath: "resources/claude-logo.png")
        case "gemini": .init(publisher: "google", name: "gemini-cli-vscode-ide-companion", iconPath: "assets/icon.png")
        default: nil
        }
    }

    @MainActor
    func icon() -> NSImage? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let roots = [".vscode", ".vscode-insiders", ".cursor"].map {
            home.appendingPathComponent($0, isDirectory: true).appendingPathComponent("extensions", isDirectory: true)
        }
        return icon(in: roots)
    }

    @MainActor
    func icon(in roots: [URL]) -> NSImage? {
        guard let url = iconURL(in: roots),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetType(source) == "public.png" as CFString,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, (1...1024).contains(width),
              let height = properties[kCGImagePropertyPixelHeight] as? Int, (1...1024).contains(height),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 128
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }

    func iconURL(in roots: [URL]) -> URL? {
        let fileManager = FileManager.default
        let prefix = "\(publisher).\(name)-"
        for root in roots {
            let resolvedRoot = root.resolvingSymlinksInPath()
            let installed = (try? fileManager.contentsOfDirectory(at: resolvedRoot,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
            let candidates = installed.filter { url in
                let folder = url.lastPathComponent.lowercased()
                guard folder.hasPrefix(prefix), let first = folder.dropFirst(prefix.count).first else { return false }
                return first.isASCII && first.isNumber
            }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending }
            for directory in candidates {
                let traits = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard traits?.isDirectory == true, traits?.isSymbolicLink == false,
                      let manifestURL = checkedFile("package.json", in: directory, byteLimit: 1_048_576),
                      let data = try? Data(contentsOf: manifestURL),
                      let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
                      manifest.publisher.lowercased() == publisher, manifest.name.lowercased() == name,
                      manifest.icon == iconPath,
                      let url = checkedFile(iconPath, in: directory, byteLimit: 1_048_576) else { continue }
                return url
            }
        }
        return nil
    }

    private func checkedFile(_ path: String, in directory: URL, byteLimit: Int) -> URL? {
        // Both relative paths come from the allowlist above, not the manifest.
        // Resolve links before looking at any bytes.
        let url = directory.appendingPathComponent(path).resolvingSymlinksInPath()
        guard url.path.hasPrefix(directory.resolvingSymlinksInPath().path + "/"),
              let traits = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              traits.isRegularFile == true, let size = traits.fileSize, (1...byteLimit).contains(size) else { return nil }
        return url
    }
}
