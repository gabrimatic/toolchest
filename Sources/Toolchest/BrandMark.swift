import AppKit

/// Toolchest's mark: a spanner crossed over a screwdriver with its handle in accent.
enum BrandMark {
    static let share: CGFloat = 0.7

    /// The spanner: an open jaw at the top right and a hole at the other end, turned to stand on the diagonal.
    private static func spanner(hole: Bool = true) -> CGPath {
        let head: CGFloat = 5.8, jaw: CGFloat = 1.95, shaft: CGFloat = 2.5, length: CGFloat = 22.4
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: -shaft))
        path.addArc(center: .zero, radius: shaft, startAngle: 1.5 * .pi, endAngle: 0.5 * .pi, clockwise: true)
        path.addLine(to: CGPoint(x: length - 8, y: shaft))
        path.addArc(center: CGPoint(x: length - 4.2, y: 0), radius: head, startAngle: 2.5, endAngle: 0.62, clockwise: true)
        path.addLine(to: CGPoint(x: length - 4.4, y: jaw))
        path.addLine(to: CGPoint(x: length - 4.4, y: -jaw))
        path.addLine(to: CGPoint(x: length - 4.2 + head * cos(0.62), y: -head * sin(0.62)))
        path.addArc(center: CGPoint(x: length - 4.2, y: 0), radius: head, startAngle: -0.62, endAngle: -2.5, clockwise: true)
        path.closeSubpath()
        let shape = hole ? path.cutting(Mark.circle(0, 0, 1.05)) : path
        var turn = CGAffineTransform(translationX: 3.2, y: 20.8).rotated(by: -.pi / 4)
        return shape.copy(using: &turn) ?? shape
    }

    /// What the screwdriver keeps clear of, so it passes behind the spanner with a clean gap.
    private static var clearance: CGPath {
        let solid = spanner(hole: false)
        return solid.copy(strokingWithWidth: 1.7, lineCap: .round, lineJoin: .round, miterLimit: 4).union(solid, using: .winding)
    }

    private static func screwdriver(_ part: CGPath) -> CGPath {
        var turn = CGAffineTransform(translationX: 2.9, y: 3.1).rotated(by: .pi / 4)
        return (part.copy(using: &turn) ?? part).subtracting(clearance, using: .winding)
    }

    private static var steel: CGPath {
        let path = CGMutablePath()
        path.addLines(between: [CGPoint(x: 0, y: -0.9), CGPoint(x: 2.2, y: -1.5), CGPoint(x: 14.4, y: -1.5), CGPoint(x: 14.4, y: 1.5), CGPoint(x: 2.2, y: 1.5), CGPoint(x: 0, y: 0.9)])
        path.closeSubpath()
        return path
    }

    static let layers = [MarkLayer(name: "spanner", path: spanner()),
                         MarkLayer(name: "handle", path: screwdriver(Mark.rounded(13.4, -3.1, 12, 6.2, 2.4)), tone: .accent),
                         MarkLayer(name: "steel", path: screwdriver(steel))]

    /// The menu bar image. `active` adds a dot under the tools, for a state that is on (Keep Awake).
    static func menuBarImage(description: String, active: Bool = false) -> NSImage {
        let dot = MarkLayer(name: "dot", path: Mark.circle(12.2, 21.6, 2.2))
        return Mark.menuBarImage(active ? [dot] + layers : layers, description: description)
    }
}
