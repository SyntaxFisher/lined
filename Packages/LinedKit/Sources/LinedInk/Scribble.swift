import CoreGraphics

/// A line scribbled back and forth over ink to take it away.
///
/// A scribble runs back and forth along one direction again and again, each time for at least a
/// stretch, however round or sharp it turns. Writing turns back too, in letters like m or w, but
/// seldom as often in one line along one direction, and a scribble takes away only strokes that lie
/// in the area it covers.
public struct Scribble: Sendable {
    private enum Tolerance {
        static let reversals = 4
        /// How much of the line runs along the direction it goes back and forth in, from 0 for a
        /// circle to 1 for a line that runs straight back and forth. Below this, the line goes round
        /// like a circle rather than back and forth.
        static let backAndForth: CGFloat = 0.4
        static let samplesPerStretch: CGFloat = 6
        static let sampleLimit = 4000
        /// A stroke is covered when this part of its line lies in the scribble's area,
        static let coveredPart: CGFloat = 0.5
        /// or this part, where the scribble crosses the stroke's line.
        static let crossedPart: CGFloat = 0.25
    }

    /// The line, evenly sampled.
    private let line: [CGPoint]
    /// The area the scribble covers: the corners of its convex hull, each edge with the area on its left.
    private let hull: [CGPoint]
    /// How close the scribble's line comes to a point it touches: half its width and the gap between samples.
    private let reach: CGFloat
    public let bounds: CGRect

    /// - Parameters:
    ///   - line: The points of the line as drawn.
    ///   - stretch: How far the line must run before a turn back counts.
    ///   - width: The width of the line.
    /// - Returns: `nil` when the line does not turn back often enough to be a scribble.
    public init?(_ line: [CGPoint], stretch: CGFloat, width: CGFloat) {
        let length = zip(line, line.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
        guard stretch > 0, length >= stretch * CGFloat(Tolerance.reversals + 1) else { return nil }
        let count = min(Tolerance.sampleLimit, Int(length / stretch * Tolerance.samplesPerStretch) + 1)
        let points = ShapeRecognizer.resampled(line, length: length, count: count)
        let spacing = length / CGFloat(count - 1)
        guard Self.reversals(in: points, stretch: stretch) >= Tolerance.reversals else { return nil }

        self.line = points
        hull = Self.convexHull(of: points)
        reach = width / 2 + spacing / 2
        bounds = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -reach, dy: -reach)
    }

    /// Whether the scribble takes away a stroke whose line runs through `points` with `width`.
    public func covers(_ points: [CGPoint], width: CGFloat) -> Bool {
        guard let first = points.first else { return false }
        let margin = reach + width / 2
        var total: CGFloat = 0
        var inside: CGFloat = 0
        for (start, end) in zip(points, points.dropFirst()) {
            let segment = start.distance(to: end)
            total += segment
            if contains(start.interpolated(to: end, by: 0.5), margin: margin) {
                inside += segment
            }
        }
        let part = total > 0 ? inside / total : (contains(first, margin: margin) ? 1 : 0)
        if part >= Tolerance.coveredPart { return true }
        guard part >= Tolerance.crossedPart else { return false }
        return points.contains { point in line.contains { $0.distance(to: point) <= margin } }
    }

    /// How often the line turns back along the direction it goes back and forth in, each time after
    /// running at least a stretch along it.
    private static func reversals(in points: [CGPoint], stretch: CGFloat) -> Int {
        guard let axis = backAndForthDirection(of: points) else { return 0 }
        var count = 0
        var heading: CGFloat = 0
        var farthest = points[0].x * axis.dx + points[0].y * axis.dy
        for point in points.dropFirst() {
            let position = point.x * axis.dx + point.y * axis.dy
            if heading == 0 {
                if abs(position - farthest) >= stretch {
                    heading = position > farthest ? 1 : -1
                    farthest = position
                }
            } else if (position - farthest) * heading > 0 {
                farthest = position
            } else if abs(position - farthest) >= stretch {
                count += 1
                heading = -heading
                farthest = position
            }
        }
        return count
    }

    /// The direction the line goes back and forth in, as a unit vector, or `nil` when it does not
    /// keep to one: the mean of the directions of its pieces, in which a piece and its reverse agree.
    private static func backAndForthDirection(of points: [CGPoint]) -> CGVector? {
        var sum = CGVector.zero
        var length: CGFloat = 0
        for (start, end) in zip(points, points.dropFirst()) {
            let piece = start.distance(to: end)
            guard piece > 0 else { continue }
            let angle = atan2(end.y - start.y, end.x - start.x)
            sum.dx += piece * cos(2 * angle)
            sum.dy += piece * sin(2 * angle)
            length += piece
        }
        guard length > 0, hypot(sum.dx, sum.dy) / length >= Tolerance.backAndForth else { return nil }
        let angle = atan2(sum.dy, sum.dx) / 2
        return CGVector(dx: cos(angle), dy: sin(angle))
    }

    /// Whether `point` lies in the scribble's area or within `margin` of it.
    private func contains(_ point: CGPoint, margin: CGFloat) -> Bool {
        guard bounds.insetBy(dx: -margin, dy: -margin).contains(point) else { return false }
        guard hull.count > 2 else {
            return zip(hull, hull.dropFirst()).contains { ShapeRecognizer.distance(from: point, toSegmentFrom: $0.0, to: $0.1) <= margin }
                || hull.first.map { $0.distance(to: point) <= margin } ?? false
        }
        let edges = zip(hull, hull.dropFirst() + hull.prefix(1))
        let isInside = edges.allSatisfy { start, end in
            (end.x - start.x) * (point.y - start.y) - (end.y - start.y) * (point.x - start.x) >= 0
        }
        return isInside || edges.contains { ShapeRecognizer.distance(from: point, toSegmentFrom: $0.0, to: $0.1) <= margin }
    }

    /// The corners of the convex hull of the points, each edge with the hull on its left.
    private static func convexHull(of points: [CGPoint]) -> [CGPoint] {
        let sorted = points.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        guard sorted.count > 2 else { return sorted }
        func cross(_ origin: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
            (a.x - origin.x) * (b.y - origin.y) - (a.y - origin.y) * (b.x - origin.x)
        }
        func chain(_ points: some Sequence<CGPoint>) -> [CGPoint] {
            var chain: [CGPoint] = []
            for point in points {
                while chain.count >= 2, cross(chain[chain.count - 2], chain[chain.count - 1], point) <= 0 {
                    chain.removeLast()
                }
                chain.append(point)
            }
            return chain
        }
        let lower = chain(sorted)
        let upper = chain(sorted.reversed())
        return Array(lower.dropLast() + upper.dropLast())
    }
}
