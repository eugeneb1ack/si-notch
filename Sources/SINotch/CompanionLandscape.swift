import SwiftUI

/// A static backdrop on a three-point pixel grid. Only the companion above it has a clock.
struct CompanionLandscape: View {
    var body: some View {
        Canvas { context, size in
            let w = Int(ceil(size.width / 3))
            guard w > 0 else { return }
            context.scaleBy(x: 3, y: size.height / 60)
            func rect(_ x: Int, _ y: Int, _ width: Int, _ height: Int) -> Path {
                Path(CGRect(x: x, y: y, width: width, height: height))
            }
            func block(_ color: Color, _ x: Int, _ y: Int, _ width: Int = 1, _ height: Int = 1) {
                context.fill(rect(x, y, width, height), with: .color(color), style: .init(antialiased: false))
            }
            let peach = Color(red: 1, green: 0.77, blue: 0.61)
            let twilight = Color(red: 0.26, green: 0.24, blue: 0.56)
            let ink = Color(red: 0.066, green: 0.076, blue: 0.19)
            context.fill(rect(0, 0, w, 60), with: .linearGradient(
                Gradient(colors: [ink, twilight, Color(red: 0.75, green: 0.44, blue: 0.7), peach]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: 36)))

            let moon = w * 87 / 100
            let glow = Color(red: 1, green: 0.92, blue: 0.76)
            context.fill(rect(0, 0, w, 36), with: .radialGradient(Gradient(colors: [peach.opacity(0.35), .clear]),
                         center: CGPoint(x: moon, y: 13), startRadius: 4, endRadius: 21))
            for (y, span) in [2, 4, 5, 5, 6, 6, 6, 6, 5, 5, 4, 2].enumerated() {
                block(glow, moon - span, 7 + y, span * 2)
            }
            for i in 1...42 {
                let x = (i * 71 + i * i * 3) % w
                let y = 2 + (i * 13) % 19
                guard abs(x - moon) > 8 else { continue }
                block(glow.opacity(i.isMultiple(of: 3) ? 1 : 0.48), x, y)
                if i.isMultiple(of: 8) {
                    block(glow.opacity(0.64), x - 1, y, 3)
                    block(glow.opacity(0.64), x, y - 1, 1, 3)
                }
            }
            for (x, y) in [(w / 3, 16), (w / 2, 22), (moon - 16, 18), (moon + 5, 24)] {
                block(peach.opacity(0.62), x, y, 24)
                block(peach.opacity(0.4), x + 4, y - 1, 14)
                block(peach.opacity(0.4), x + 8, y - 2, 7)
                block(peach.opacity(0.42), x - 6, y + 2, 11)
            }

            // Step the ridgelines at integer coordinates to keep their edges crisp at any width.
            func ridge(_ heights: [Int], _ color: Color) {
                var path = Path()
                for x in 0..<w {
                    let position = Double(x * (heights.count - 1)) / Double(w)
                    let i = Int(position)
                    let y = heights[i] + Int((position - Double(i)) * Double(heights[i+1] - heights[i]))
                    path.addPath(rect(x, y, 1, 40 - y))
                }
                context.fill(path, with: .color(color), style: .init(antialiased: false))
            }
            ridge([23, 28, 20, 29, 24, 32, 27, 31, 23, 28, 30, 34, 28, 24, 32, 35, 29, 25],
                  Color(red: 0.61, green: 0.39, blue: 0.66))
            ridge([31, 20, 28, 34, 27, 31, 25, 29, 34, 36, 31, 28, 35, 37, 32, 29], twilight)
            let pine = Color(red: 0.135, green: 0.148, blue: 0.36)
            ridge([30, 38, 34, 27, 32, 37, 39, 35, 32, 37, 38, 31], pine)
            context.fill(rect(0, 40, w, 20), with: .linearGradient(
                Gradient(colors: [Color(red: 0.83, green: 0.53, blue: 0.75), twilight, pine]),
                startPoint: CGPoint(x: 0, y: 40), endPoint: CGPoint(x: 0, y: 54)))
            for i in 0..<60 {
                block(glow.opacity(0.35), (i * 37) % w, 40 + (i * 7) % 13, 2 + i % 9)
            }
            for (y, width) in [16, 8, 13, 5, 9, 3, 5].enumerated() {
                block(glow.opacity(0.82), moon - width / 2 + y % 2, 40 + y, width)
            }
            func fir(_ x: Int, _ base: Int, _ h: Int, _ color: Color) {
                for dy in 0..<h {
                    let radius = max(0, dy / 4 - (dy % 5 == 0 ? 1 : 0))
                    block(color, x - radius, base - h + dy, 2 * radius + 1)
                }
            }
            for i in 0..<18 {
                fir(w / 2 - i * 3, 45, 7 + (i * 7) % 13, pine)
                fir(w - i * 2, 40, 3 + (i * 5) % 7, pine)
            }
            for (x, h) in [(w - 1, 30), (w - 6, 21), (w - 12, 14), (w / 3, 23), (w / 3 + 9, 16)] {
                fir(x, 53, h, ink)
            }
            for x in 0..<w {
                let y = x > w / 2 ? 50 - max(0, (x - w + 18) / 4) : 43 + x * 14 / w
                block(ink, x, y, 1, 60 - y)
                block(Color(red: 0.22, green: 0.42, blue: 0.48), x, y, 1, 2)
                if x % 7 < 3 { block(.mint.opacity(0.5), x, y) }
                if x % 11 < 3 { block(twilight.opacity(0.65), x, y + 3 + x % 3) }
                if x % 13 == 3 && abs(x - w * 72 / 100) > 19 {
                    block(.mint.opacity(0.7), x, y - 2, 1, 2)
                    block(peach, x, y - 3)
                }
            }
        }
        .overlay(LinearGradient(stops: [
            .init(color: Color(red: 0.065, green: 0.064, blue: 0.16).opacity(0.94), location: 0),
            .init(color: Color(red: 0.09, green: 0.08, blue: 0.22).opacity(0.72), location: 0.32),
            .init(color: .clear, location: 0.64)
        ], startPoint: .leading, endPoint: .trailing))
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
