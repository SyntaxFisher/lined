import CoreGraphics

/// The edge of the canvas that a floating tool bar rests at.
public enum DockEdge: String, Codable, CaseIterable, Sendable {
    case top
    case bottom
    case leading
    case trailing

    /// Whether a bar at this edge lays its tools out in a row.
    public var isHorizontal: Bool {
        self == .top || self == .bottom
    }

    /// The edge closest to a point, for docking a bar where it was dropped.
    ///
    /// - Parameter point: A point in a container of the given size, with `x` measured from the leading edge.
    public static func nearest(to point: CGPoint, in size: CGSize) -> DockEdge {
        let distances: [(edge: DockEdge, distance: CGFloat)] = [
            (.bottom, size.height - point.y),
            (.top, point.y),
            (.leading, point.x),
            (.trailing, size.width - point.x),
        ]
        return distances.min { $0.distance < $1.distance }!.edge
    }

    /// The edge a point has come close to, for turning a bar towards it while it is dragged.
    ///
    /// - Returns: The closest edge if the point is within `reach` of it, else `nil`.
    public static func nearest(to point: CGPoint, in size: CGSize, within reach: CGFloat) -> DockEdge? {
        let edge = nearest(to: point, in: size)
        let distance: CGFloat = switch edge {
        case .top: point.y
        case .bottom: size.height - point.y
        case .leading: point.x
        case .trailing: size.width - point.x
        }
        return distance <= reach ? edge : nil
    }
}
