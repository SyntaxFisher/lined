import UIKit

/// The knobs on a shape that was tapped, which show where a finger changes the shape.
///
/// The view lies above the canvas and only shows the knobs; touches go through to the canvas.
final class ShapeHandlesView: UIView {
    private enum Knob {
        static let diameter: CGFloat = 14
        /// A touch this close to a knob's middle takes hold of it.
        static let reach: CGFloat = 22
    }

    private var knobs: [UIView] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Shows a knob at each of the points, in this view's coordinates. No points, no knobs.
    func show(_ points: [CGPoint]) {
        while knobs.count > points.count {
            knobs.removeLast().removeFromSuperview()
        }
        while knobs.count < points.count {
            let knob = makeKnob()
            addSubview(knob)
            knobs.append(knob)
        }
        for (knob, point) in zip(knobs, points) {
            knob.center = point
        }
    }

    /// The knob a touch at `point` takes hold of, with where its middle is.
    func knob(near point: CGPoint) -> (index: Int, center: CGPoint)? {
        func distance(_ index: Int) -> CGFloat {
            hypot(knobs[index].center.x - point.x, knobs[index].center.y - point.y)
        }
        guard let nearest = knobs.indices.min(by: { distance($0) < distance($1) }), distance(nearest) <= Knob.reach else { return nil }
        return (nearest, knobs[nearest].center)
    }

    private func makeKnob() -> UIView {
        let knob = UIView(frame: CGRect(x: 0, y: 0, width: Knob.diameter, height: Knob.diameter))
        knob.backgroundColor = .white
        knob.layer.cornerRadius = Knob.diameter / 2
        knob.layer.borderWidth = 2
        knob.layer.borderColor = tintColor.cgColor
        knob.layer.shadowColor = UIColor.black.cgColor
        knob.layer.shadowOpacity = 0.25
        knob.layer.shadowRadius = 2
        knob.layer.shadowOffset = CGSize(width: 0, height: 1)
        return knob
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        knobs.forEach { $0.layer.borderColor = tintColor.cgColor }
    }
}
