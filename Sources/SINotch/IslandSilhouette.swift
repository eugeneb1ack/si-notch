import SwiftUI

/// The small inward shoulders meet the display's top edge. Unlike a floating
/// rounded rectangle this reads as a continuation of the physical camera cutout.
struct IslandSilhouette: Shape {
    var shoulder: CGFloat
    var bottomRadius: CGFloat
    var droplet: CGFloat = 0
    var floating = false

    static func surface(progress: CGFloat, shoulder: CGFloat, floating: Bool, reduceMotion: Bool) -> Self {
        let t = min(1, max(0, progress))
        let drop = reduceMotion || floating ? 0 : sin(t * .pi)
        return Self(shoulder: shoulder + (14 - shoulder) * t + 3 * drop,
                    bottomRadius: floating ? 15 + 9 * t : 13 + 13 * t + 14 * drop,
                    droplet: drop, floating: floating)
    }

    /// Use the drawn contour for hover too. AppKit's screen Y axis is opposite
    /// to SwiftUI's local path; transparent shoulders/corners are not targets.
    func contains(_ point: CGPoint, inScreenFrame frame: CGRect) -> Bool {
        guard frame.contains(point) else { return false }
        let local = CGPoint(x: point.x - frame.minX, y: frame.maxY - point.y)
        return path(in: CGRect(origin: .zero, size: frame.size)).contains(local)
    }

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { AnimatablePair(AnimatablePair(shoulder, bottomRadius), droplet) }
        set { shoulder = newValue.first.first; bottomRadius = newValue.first.second; droplet = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        if floating {
            let radius = max(0, min(bottomRadius, min(rect.width, rect.height) / 2))
            return Path(roundedRect: rect, cornerRadius: radius)
        }
        let s = max(0, min(shoulder, min(rect.width / 4, rect.height / 3)))
        let r = max(0, min(bottomRadius, min((rect.width - 2 * s) / 2, rect.height - s)))
        let lift = min(19, rect.height * 0.105) * max(0, min(1, droplet))
        let left = rect.minX + s, right = rect.maxX - s
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: right, y: rect.minY + s), control: CGPoint(x: right, y: rect.minY))
        let waist = min(lift * 0.46, rect.width * 0.025)
        let sideEnd = max(rect.minY + s, rect.maxY - r - lift)
        let middle = (rect.minY + s + sideEnd) / 2
        p.addCurve(to: CGPoint(x: right, y: sideEnd),
                   control1: CGPoint(x: right, y: middle), control2: CGPoint(x: right - waist, y: middle))
        p.addQuadCurve(to: CGPoint(x: right - r, y: rect.maxY - lift), control: CGPoint(x: right, y: rect.maxY - lift))
        // A shallow curved belly contracts into the final straight bottom edge.
        // It follows the live window geometry instead of running a second clock.
        p.addCurve(to: CGPoint(x: left + r, y: rect.maxY - lift),
                   control1: CGPoint(x: right - r - (right - left - 2 * r) / 3, y: rect.maxY + lift / 3),
                   control2: CGPoint(x: left + r + (right - left - 2 * r) / 3, y: rect.maxY + lift / 3))
        p.addQuadCurve(to: CGPoint(x: left, y: rect.maxY - r - lift), control: CGPoint(x: left, y: rect.maxY - lift))
        p.addCurve(to: CGPoint(x: left, y: rect.minY + s),
                   control1: CGPoint(x: left + waist, y: middle), control2: CGPoint(x: left, y: middle))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY), control: CGPoint(x: left, y: rect.minY))
        p.closeSubpath()
        return p
    }
}
