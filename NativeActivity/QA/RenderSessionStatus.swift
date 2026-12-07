import AppKit
import SwiftUI

/// Standalone screen-agnostic draw test of the exact WidgetKit SwiftUI view.
@main struct RenderSessionStatus {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        precondition(CommandLine.arguments.count >= 2)
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let cases: [(String, CGFloat, LiveSessionCounts)] = [
            ("idle", 260, .init(working: 0, attention: 0)),
            ("working", 260, .init(working: 2, attention: 0, provider: .codex)),
            ("reply", 260, .init(working: 1, attention: 1, provider: .hermes)),
            ("approval-narrow", 202, .init(working: 2, attention: 3, needsApproval: true,
                                           provider: .claude, focusedCount: 1)),
            ("unknown", 260, .init(working: 0, attention: 1))
        ]
        var normalCardHeights: [Int] = []
        for (name, width, summary) in cases {
            let content = SessionStatusView(summary: summary, companion: "cat", style: .expanded)
                .frame(width: width)
                .environment(\.displayScale, 2)
                .environment(\.colorScheme, .dark)
                .preferredColorScheme(.dark)
                .foregroundStyle(.white)
                .background(.black)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            guard let image = renderer.cgImage, image.width == Int(width * 2),
                  (100...290).contains(image.height) else { fatalError("Missing or overflowing native card: \(name)") }
            let bitmap = NSBitmapImageRep(cgImage: image)
            guard let pixels = bitmap.representation(using: .png, properties: [:]), pixels.count > 1_000 else {
                fatalError("Blank render: \(name)")
            }
            if width == 260 { normalCardHeights.append(image.height) }
            try pixels.write(to: folder.appendingPathComponent("\(name).png"))
            print("Rendered \(name): \(image.width)x\(image.height)")
        }
        // The only allowed normal-width height change is adding/removing the
        // one real secondary line. The card must not reflow as status changes.
        if let min = normalCardHeights.min(), let max = normalCardHeights.max() {
            precondition(max - min <= 38, "The glance-card dimensions jump between states: \(normalCardHeights)")
        }
        // The production compact trailing view must draw nothing at all in quiet mode.
        let quiet = LiveSessionCounts(working: 0, attention: 0)
        let empty = SessionStatusView(summary: quiet, companion: "cat", style: .count)
            .frame(width: 22, height: 20).foregroundStyle(.white).background(.black)
        let renderer = ImageRenderer(content: empty)
        renderer.scale = 2
        guard let cgImage = renderer.cgImage else { fatalError("Missing quiet count render") }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        for x in 0..<bitmap.pixelsWide {
            for y in 0..<bitmap.pixelsHigh {
                guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      pixel.redComponent + pixel.greenComponent + pixel.blueComponent < 0.03 else {
                    fatalError("The quiet compact indicator rendered a number or badge")
                }
            }
        }
        let mark = SessionStatusView(summary: quiet, companion: "cat", style: .mark)
            .frame(width: 26, height: 22).environment(\.displayScale, 2).background(.black)
        let art = ImageRenderer(content: mark)
        art.scale = 2
        if let icon = art.cgImage,
           let png = NSBitmapImageRep(cgImage: icon).representation(using: .png, properties: [:]) {
            try png.write(to: folder.appendingPathComponent("idle-compact.png"))
        }

    }
}
