import AppKit
import Foundation
import SINotchCore

/// The widget must not run the AppKit sprite timer in a system process. Bake the
/// exact settled 1x and 2x frames from the app's renderer during packaging.
@MainActor
enum LiveCompanionArtwork {
    private static func bitmap(style: CompanionStyle, status: AgentStatus, scale: Int) -> NSBitmapImageRep? {
        let sprite = PixelCompanion.frame(style: style, status: status, time: 0,
                                          reduceMotion: true, detailed: scale == 2)
        return CompanionRaster.image(sprite: sprite, pose: .target(status)).map(NSBitmapImageRep.init(cgImage:))
    }

    static func export(to directory: URL) throws {
        // Only write to a new directory supplied by the build; never overwrite files.
        guard !FileManager.default.fileExists(atPath: directory.path) else { throw CocoaError(.fileWriteFileExists) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        for style in CompanionStyle.allCases {
            for status in [AgentStatus.idle, .working, .waiting, .approval] {
                for scale in [1, 2] {
                    guard let bitmap = bitmap(style: style, status: status, scale: scale),
                          let png = bitmap.representation(using: .png, properties: [:]) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    let suffix = scale == 2 ? "@2x" : ""
                    try png.write(to: directory.appendingPathComponent("live-\(style.rawValue)-\(status.rawValue)\(suffix).png"), options: .withoutOverwriting)
                }
            }
        }
    }
}
