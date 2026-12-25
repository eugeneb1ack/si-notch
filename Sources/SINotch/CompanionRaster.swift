import CoreGraphics
import Foundation
import SINotchCore

/// Reuse tiny native-resolution pixel frames instead of rebuilding and drawing
/// hundreds of vector rectangles on every animation tick. Layout and opacity
/// stay in the view. Pixels are replicated to the backing grid so enlarged
/// previews stay sharp even when a hosting view ignores image interpolation.
@MainActor
enum CompanionRaster {
    // A repeated native pose should not rebuild or hash a 1,600-cell array.
    enum Frame: Hashable {
        case native(CompanionStyle, AgentStatus, PixelMotion, detailed: Bool)
        case pixels(PixelCompanion)

        var dimension: Int {
            switch self {
            case let .native(_, _, _, detailed): return detailed ? 40 : PixelCompanion.side
            case let .pixels(sprite): return sprite.dimension
            }
        }

        var sprite: PixelCompanion {
            switch self {
            case let .native(style, status, motion, detailed):
                return PixelCompanion.frame(style: style, status: status, motion: motion, detailed: detailed)
            case let .pixels(sprite): return sprite
            }
        }
    }
    private struct Key: Hashable {
        let frame: Frame
        let red: Double
        let green: Double
        let blue: Double
        let pixelsPerCell: Int
        let colors: [String: String]?
    }
    private static var images: [Key: CGImage] = [:]
    private static var imageBytes = 0
    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    // A stable base coat keeps each pet recognizable as the status light changes.
    private static let coats: [CompanionStyle: (Double, Double, Double)] = [
        .robot: (0.20, 0.78, 0.94), .cat: (0.79, 0.67, 0.58), .sprout: (0.38, 0.78, 0.34),
        .ghost: (0.58, 0.46, 0.95), .fox: (0.97, 0.47, 0.24), .frog: (0.53, 0.80, 0.29),
        .penguin: (0.18, 0.34, 0.57), .owl: (0.63, 0.36, 0.26),
        .octopus: (1, 0.44, 0.56), .dragon: (0.33, 0.63, 0.93)
    ]

    static func image(sprite: PixelCompanion, pose: CompanionPose, pixelsPerCell: Int = 1,
                      customColors: [String: String]? = nil) -> CGImage? {
        image(frame: .pixels(sprite), pose: pose, pixelsPerCell: pixelsPerCell, customColors: customColors)
    }

    static func image(frame: Frame, pose: CompanionPose, pixelsPerCell: Int = 1,
                      customColors: [String: String]? = nil) -> CGImage? {
        let scale = max(1, pixelsPerCell)
        let key = Key(frame: frame, red: pose.red, green: pose.green, blue: pose.blue, pixelsPerCell: scale, colors: customColors)
        if let image = images[key] { return image }
        let sprite = frame.sprite
        let coat = sprite.style.flatMap { coats[$0] }
        let blend = coat == nil ? 0.20 : 0.88
        let red = pose.red * (1 - blend) + (coat?.0 ?? 1) * blend
        let green = pose.green * (1 - blend) + (coat?.1 ?? 1) * blend
        let blue = pose.blue * (1 - blend) + (coat?.2 ?? 1) * blend
        let palette: [Character: (Double, Double, Double)] = [
            "#": (red, green, blue),
            "L": (pose.red, pose.green, pose.blue),
            "A": (0.15, 0.10, 0.20), "U": (0.13, 0.19, 0.33),
            "J": (1.0, 0.51, 0.13), "Y": (1.0, 0.78, 0.28), "R": (0.78, 0.28, 0.14),
            "Z": (0.71, 0.16, 0.36), "O": (1, 0.38, 0.44), "G": (0.28, 0.84, 0.78),
            "V": (0.09, 0.14, 0.22), "I": (0.39, 0.56, 0.73),
            "H": (red * 0.55 + 0.45, green * 0.55 + 0.45, blue * 0.55 + 0.45),
            "S": (red * 0.55, green * 0.55, blue * 0.55),
            "D": (red * 0.28, green * 0.28, blue * 0.28),
            "E": (0.035, 0.06, 0.055), "T": (0.98, 0.98, 0.94),
            "M": (0.98, 0.92, 0.79), "P": (0.95, 0.64, 0.60),
            "F": (0.91, 0.68, 0.51), "B": (0.39, 0.26, 0.22),
            "C": (red * 0.35 + 0.65, green * 0.35 + 0.65, blue * 0.35 + 0.65),
            "K": (0.16, 0.19, 0.22), "W": (0.49, 0.55, 0.57)
        ]
        func byte(_ value: Double) -> UInt8 { UInt8((min(1, max(0, value)) * 255).rounded()) }
        var colors = palette.mapValues { [byte($0.0), byte($0.1), byte($0.2), UInt8(255)] }
        if let customColors {
            colors["*"] = colors["L"]
            for (symbol, hex) in customColors {
                guard let key = symbol.first, let rgb = UInt32(hex.dropFirst(), radix: 16) else { continue }
                colors[key] = [UInt8((rgb >> 16) & 255), UInt8((rgb >> 8) & 255), UInt8(rgb & 255), 255]
            }
        }
        var pixels = [UInt8]()
        let side = sprite.dimension * scale
        pixels.reserveCapacity(side * side * 4)
        for y in 0..<sprite.dimension {
            var row = [UInt8]()
            row.reserveCapacity(side * 4)
            for x in 0..<sprite.dimension {
                let pixel = colors[sprite[x, y]] ?? [0, 0, 0, 0]
                for _ in 0..<scale { row.append(contentsOf: pixel) }
            }
            for _ in 0..<scale { pixels.append(contentsOf: row) }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: side, height: side,
                bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        // Bound transient color-transition frames as well as settled poses.
        if images.count >= 64 || imageBytes + pixels.count > 2 * 1024 * 1024 {
            images.removeAll(keepingCapacity: true)
            imageBytes = 0
        }
        imageBytes += pixels.count
        images[key] = image
        return image
    }
}
