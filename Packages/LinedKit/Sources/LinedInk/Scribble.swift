import CoreGraphics

/// A line scribbled back and forth over ink to take it away.
///
/// A scribble runs back and forth along one direction again and again, each time for at least a
/// stretch, in sharp turns or narrow loops. Writing turns back too, in letters like m, w or l, but
/// its round arches and loops and the strokes joining them run across that direction much more,
/// and a scribble takes away only strokes that lie in the area it covers.
public struct Scribble: Sendable {
    private enum Tolerance {
        static let reversals = 4
        /// Below this much back and forth, the line goes round like a circle or joined-up writing.
        static let backAndForth: CGFloat = 0.6
        static let samplesPerStretch: CGFloat = 6
        static let sampleLimit = 4000
        /// A stroke is covered when this part of its line lies in the scribble's area,
        static let coveredPart: CGFloat = 0.5
        /// or this part, where the scribble crosses the stroke's line.
        static let crossedPart: CGFloat = 0.25
    }

    /// The line from its first turn back to its last, evenly sampled: the scribbling itself, without
    /// the way into it and out of it.
    private let turning: ArraySlice<CGPoint>
    /// The area the scribble covers: the corners of its convex hull, each edge with the area on its left.
    private let hull: [CGPoint]
    /// How close the scribble's line comes to a point it touches: half its width and the gap between samples.
    private let reach: CGFloat
    public let bounds: CGRect

    /// What tells a line apart as a scribble.
    public struct Measure: Sendable, Equatable {
        public let length: CGFloat
        /// How much of the line runs along the direction it goes back and forth in, from 0 for a
        /// circle to 1 for a line that runs straight back and forth.
        public let backAndForth: CGFloat
        /// How often the line turns back along that direction, each time after running a stretch.
        public let reversals: Int

        public var isScribble: Bool {
            backAndForth >= Tolerance.backAndForth && reversals >= Tolerance.reversals
        }
    }

    /// How much of a stroke lies under a scribble.
    public struct Coverage: Sendable, Equatable {
        /// The part of the stroke's line that lies in the scribble's area.
        public let part: CGFloat
        /// Whether the scribble's line touches the stroke's line, or `nil` where too little of the
        /// stroke lies in the scribble's area for that to matter.
        public let isCrossed: Bool?

        public var isCovered: Bool {
            part >= Tolerance.coveredPart || (part >= Tolerance.crossedPart && isCrossed == true)
        }
    }

    /// - Parameters:
    ///   - line: The points of the line as drawn.
    ///   - stretch: How far the line must run before a turn back counts.
    ///   - width: The width of the line.
    /// - Returns: `nil` when the line does not go back and forth often enough to be a scribble.
    public init?(_ line: [CGPoint], stretch: CGFloat, width: CGFloat) {
        guard let samples = Samples(line, stretch: stretch) else { return nil }
        let (measure, turns) = Self.measure(samples, stretch: stretch)
        guard measure.isScribble, let first = turns.first, let last = turns.last else { return nil }
        turning = samples.points[first...last]
        hull = Self.convexHull(of: samples.points)
        reach = width / 2 + samples.spacing / 2
        bounds = samples.points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -reach, dy: -reach)
    }

    /// Measures `line` the way a scribble is told apart, whether or not it is one.
    public static func measure(_ line: [CGPoint], stretch: CGFloat) -> Measure {
        guard let samples = Samples(line, stretch: stretch) else { return Measure(length: 0, backAndForth: 0, reversals: 0) }
        return measure(samples, stretch: stretch).measure
    }

    /// Whether the scribble takes away a stroke whose line runs through `points` with `width`.
    public func covers(_ points: [CGPoint], width: CGFloat) -> Bool {
        coverage(of: points, width: width).isCovered
    }

    /// How much of a stroke whose line runs through `points` with `width` lies under the scribble.
    public func coverage(of points: [CGPoint], width: CGFloat) -> Coverage {
        guard let first = points.first else { return Coverage(part: 0, isCrossed: nil) }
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
        guard part >= Tolerance.crossedPart, part < Tolerance.coveredPart else { return Coverage(part: part, isCrossed: nil) }
        let isCrossed = points.contains { point in turning.contains { $0.distance(to: point) <= margin } }
        return Coverage(part: part, isCrossed: isCrossed)
    }

    /// The line evenly sampled, a few times per stretch.
    private struct Samples {
        let points: [CGPoint]
        let spacing: CGFloat

        init?(_ line: [CGPoint], stretch: CGFloat) {
            let length = zip(line, line.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
            guard stretch > 0, length > 0 else { return nil }
            let count = max(2, min(Tolerance.sampleLimit, Int(length / stretch * Tolerance.samplesPerStretch) + 1))
            points = ShapeRecognizer.resampled(line, length: length, count: count)
            spacing = length / CGFloat(count - 1)
        }

        var length: CGFloat { spacing * CGFloat(points.count - 1) }
    }

    /// The measure of the line, and the indices of the samples where it turns back.
    private static func measure(_ samples: Samples, stretch: CGFloat) -> (measure: Measure, turns: [Int]) {
        let (direction, backAndForth) = backAndForthDirection(of: samples.points)
        let turns = turns(in: samples.points, along: direction, stretch: stretch)
        return (Measure(length: samples.length, backAndForth: backAndForth, reversals: turns.count), turns)
    }

    /// Where the line turns back along the direction it goes back and forth in, each time after
    /// running at least a stretch along it: the indices of the points farthest along before each turn.
    private static func turns(in points: [CGPoint], along axis: CGVector, stretch: CGFloat) -> [Int] {
        var turns: [Int] = []
        var heading: CGFloat = 0
        var farthest = (index: 0, position: points[0].x * axis.dx + points[0].y * axis.dy)
        for (index, point) in points.enumerated().dropFirst() {
            let position = point.x * axis.dx + point.y * axis.dy
            if heading == 0 {
                if abs(position - farthest.position) >= stretch {
                    heading = position > farthest.position ? 1 : -1
                    farthest = (index, position)
                }
            } else if (position - farthest.position) * heading > 0 {
                farthest = (index, position)
            } else if abs(position - farthest.position) >= stretch {
                turns.append(farthest.index)
                heading = -heading
                farthest = (index, position)
            }
        }
        return turns
    }

    /// The direction the line goes back and forth in, as a unit vector, and how much of the line runs
    /// along it: the mean of the directions of its pieces, in which a piece and its reverse agree.
    private static func backAndForthDirection(of points: [CGPoint]) -> (CGVector, CGFloat) {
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
        let angle = atan2(sum.dy, sum.dx) / 2
        return (CGVector(dx: cos(angle), dy: sin(angle)), length > 0 ? hypot(sum.dx, sum.dy) / length : 0)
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
