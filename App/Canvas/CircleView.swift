import LinedModel
import UIKit

/// A passage that was circled to have it explained.
struct CircledPassage: Identifiable, Equatable {
    let id = UUID()
    let pageID: Page.ID
    /// The part of the page, in page points.
    let region: CGRect
    /// Where the canvas showed it, in the canvas's coordinates.
    let place: CGRect
}

/// The line drawn around a passage for the AI. It is no ink: it goes when the explanation is closed.
///
/// The view is laid out in document points and scaled with the canvas, so the line stays on its passage.
final class CircleView: UIView {
    private let line = CAShapeLayer()
    private(set) var points: [CGPoint] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        line.fillColor = nil
        line.lineCap = .round
        line.lineJoin = .round
        line.actions = ["path": NSNull(), "lineWidth": NSNull(), "strokeColor": NSNull()]
        layer.addSublayer(line)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// - Parameter width: The width of the line in the view's points.
    func begin(at point: CGPoint, width: CGFloat) {
        points = [point]
        line.lineWidth = width
        line.strokeColor = tintColor.withAlphaComponent(0.75).cgColor
        draw()
    }

    func extend(to point: CGPoint) {
        points.append(point)
        draw()
    }

    func clear() {
        guard !points.isEmpty else { return }
        points = []
        line.path = nil
    }

    private func draw() {
        let path = CGMutablePath()
        path.addLines(between: points)
        line.path = path
    }
}
