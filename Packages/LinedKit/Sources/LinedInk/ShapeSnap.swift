import CoreGraphics
import Foundation

/// What a corner or an end of a shape that is being drawn or changed clings to when it comes
/// close: the shapes that are there already, and the horizontal and the vertical.
///
/// The pull is light. A point clings only within `reach`, and lets go as soon as it is moved out
/// of it again.
public struct ShapeSnap: Sendable {
    private enum Tolerance {
        /// A side this close to horizontal or vertical becomes so.
        static let axis: CGFloat = 4 * .pi / 180
    }

    private let shapes: [RecognizedShape]
    private let reach: CGFloat

    /// - Parameters:
    ///   - shapes: The shapes to cling to.
    ///   - reach: How close a point has to come to cling.
    public init(shapes: [RecognizedShape], reach: CGFloat) {
        self.shapes = shapes
        self.reach = reach
    }

    /// Where `point` comes to lie: on the nearest corner or end of a shape within reach, else on
    /// the nearest line of one, else where the side to one of its `neighbours` on its own shape is
    /// horizontal or vertical, else where it is.
    public func snapped(_ point: CGPoint, neighbours: [CGPoint] = []) -> CGPoint {
        let corners = shapes.flatMap(\.handles)
        if let corner = nearest(of: corners, to: point) {
            return corner
        }
        if let onLine = nearest(of: shapes.map { $0.nearestPoint(to: point) }, to: point) {
            return onLine
        }
        let aligned = neighbours.compactMap { neighbour -> (point: CGPoint, turn: CGFloat)? in
            let side = CGVector(dx: point.x - neighbour.x, dy: point.y - neighbour.y)
            guard hypot(side.dx, side.dy) > reach else { return nil }
            let horizontal = atan2(abs(side.dy), abs(side.dx))
            if horizontal <= Tolerance.axis {
                return (CGPoint(x: point.x, y: neighbour.y), horizontal)
            }
            if .pi / 2 - horizontal <= Tolerance.axis {
                return (CGPoint(x: neighbour.x, y: point.y), .pi / 2 - horizontal)
            }
            return nil
        }
        return aligned.min { $0.turn < $1.turn }?.point ?? point
    }

    /// The shape with its ends where they cling. Only a line that is not closed has ends. Its
    /// first end stays where it is unless a shape is near; its last end may also turn the side
    /// that leads to it horizontal or vertical.
    public func snapped(_ shape: RecognizedShape) -> RecognizedShape {
        guard case .polyline(var corners, false) = shape, corners.count >= 2 else { return shape }
        corners[0] = snapped(corners[0])
        let last = corners.count - 1
        corners[last] = snapped(corners[last], neighbours: [corners[last - 1]])
        return .polyline(corners: corners, isClosed: false)
    }

    /// The shape with one of its handles moved to where `point` clings. Only corners cling; an
    /// ellipse grows as freely as it is pulled.
    public func movingHandle(of shape: RecognizedShape, at index: Int, to point: CGPoint) -> RecognizedShape {
        guard case .polyline(let corners, let isClosed) = shape else {
            return shape.movingHandle(at: index, to: point)
        }
        let beside = [index - 1, index + 1].compactMap { neighbour -> CGPoint? in
            if corners.indices.contains(neighbour) { return corners[neighbour] }
            return isClosed ? corners[(neighbour + corners.count) % corners.count] : nil
        }
        return shape.movingHandle(at: index, to: snapped(point, neighbours: beside))
    }

    private func nearest(of candidates: [CGPoint], to point: CGPoint) -> CGPoint? {
        candidates
            .map { ($0, $0.distance(to: point)) }
            .filter { $0.1 <= reach }
            .min { $0.1 < $1.1 }?.0
    }
}
