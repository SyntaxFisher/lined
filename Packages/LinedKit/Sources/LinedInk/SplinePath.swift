import CoreGraphics

extension CGPath {
    /// The line of a uniform cubic spline as Bézier curves, which draw exactly the same line.
    ///
    /// The spline runs from its first to its last control point, as PencilKit draws the path of a
    /// stroke: beyond either end, the control points go on as the mirror image of what comes before.
    public static func uniformCubicSpline(controlPoints points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first, let last = points.last else { return path }
        path.move(to: first)
        guard points.count > 1 else {
            path.addLine(to: first)
            return path
        }
        for index in 0..<(points.count - 1) {
            let (start, end) = (points[index], points[index + 1])
            let next = index + 2 < points.count ? points[index + 2] : CGPoint(x: 2 * last.x - start.x, y: 2 * last.y - start.y)
            path.addCurve(
                to: CGPoint(x: (start.x + 4 * end.x + next.x) / 6, y: (start.y + 4 * end.y + next.y) / 6),
                control1: CGPoint(x: (2 * start.x + end.x) / 3, y: (2 * start.y + end.y) / 3),
                control2: CGPoint(x: (start.x + 2 * end.x) / 3, y: (start.y + 2 * end.y) / 3)
            )
        }
        return path
    }
}
