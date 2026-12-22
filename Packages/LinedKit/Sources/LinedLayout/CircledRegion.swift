import CoreGraphics

/// The part of a page that somebody drew a circle around.
public enum CircledRegion {
    private enum Metrics {
        /// A line that stays within this is a tap, not a circle.
        static let shortestExtent: CGFloat = 12
        /// Room around the circle, so that writing the circle cuts through is seen whole.
        static let margin: CGFloat = 8
        /// What is circled or only underlined is shown with at least this much around it.
        static let smallestSide: CGFloat = 56
    }

    /// - Parameters:
    ///   - line: The drawn line in page points. It need not be closed.
    /// - Returns: The region in page points, inside the page, or `nil` when nothing on the page was circled.
    public static func bounds(of line: [CGPoint], pageSize: CGSize) -> CGRect? {
        guard let first = line.first else { return nil }
        let extent = line.dropFirst().reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        guard max(extent.width, extent.height) >= Metrics.shortestExtent else { return nil }
        let region = extent.insetBy(
            dx: -max(Metrics.margin, (Metrics.smallestSide - extent.width) / 2),
            dy: -max(Metrics.margin, (Metrics.smallestSide - extent.height) / 2)
        ).intersection(CGRect(origin: .zero, size: pageSize))
        return region.isNull || min(region.width, region.height) < Metrics.shortestExtent ? nil : region
    }
}
