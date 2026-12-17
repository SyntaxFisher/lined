import LinedInk
import LinedModel
import PencilKit
import UIKit

/// What the canvas shows, for a diagnostics report. Places and sizes are in document points.
struct CanvasSnapshot: Encodable {
    let zoom: Rounded
    /// Document points per page point.
    let documentScale: Rounded
    let visibleRect: [Rounded]
    let pageFrames: [[Rounded]]
    let tools: ToolSettings
}

/// A stroke as the pen drew it.
struct StrokeRecord: Encodable {
    let id: UUID
    let color: String
    let width: Rounded
    let zoom: Rounded
    /// What the stroke snapped to, if it is a shape.
    let shape: String?
    /// For each point: x and y in document points, seconds since the stroke began, force, and azimuth
    /// and altitude in radians.
    let points: [[Rounded]]

    init(_ stroke: PKStroke, zoom: CGFloat) {
        id = stroke.id
        color = stroke.ink.color.hexadecimal
        width = Rounded(stroke.lineWidthInDrawing)
        self.zoom = Rounded(zoom, places: 3)
        shape = stroke.shape.map { String(describing: $0) }
        points = stroke.path.map { point in
            let location = point.location.applying(stroke.transform)
            return [
                Rounded(location.x), Rounded(location.y), Rounded(point.timeOffset, places: 4),
                Rounded(point.force, places: 3), Rounded(point.azimuth, places: 3), Rounded(point.altitude, places: 3),
            ]
        }
    }
}

/// How a stroke of the pen was measured as a scribble, and what lay beneath it.
struct ScribbleRecord: Encodable {
    struct Beneath: Encodable {
        let stroke: UUID
        let part: Rounded
        let isCrossed: Bool?
        let isCovered: Bool
    }

    let stroke: UUID
    let stretch: Rounded
    let length: Rounded
    let backAndForth: Rounded
    let reversals: Int
    let isScribble: Bool
    /// The strokes drawn before it whose bounds meet the scribble's, when it is one.
    let beneath: [Beneath]

    init(stroke: UUID, measure: Scribble.Measure, stretch: CGFloat, beneath: [(PKStroke, Scribble.Coverage)]) {
        self.stroke = stroke
        self.stretch = Rounded(stretch)
        length = Rounded(measure.length)
        backAndForth = Rounded(measure.backAndForth, places: 3)
        reversals = measure.reversals
        isScribble = measure.isScribble
        self.beneath = beneath.map { stroke, coverage in
            Beneath(stroke: stroke.id, part: Rounded(coverage.part, places: 3), isCrossed: coverage.isCrossed, isCovered: coverage.isCovered)
        }
    }
}

/// The pen held still while it drew a line, with the line as drawn and what became of it.
struct PenHoldRecord: Encodable {
    let length: Rounded
    let zoom: Rounded
    /// The shape the line was read as, if any.
    let shape: String?
    /// Whether the line was no shape and was smoothed.
    let isSmoothed: Bool
    let points: [[Rounded]]
}

/// A stroke of the eraser.
struct EraserRecord: Encodable {
    let diameter: Rounded
    let zoom: Rounded
    /// The places the eraser passed, in document points.
    let points: [[Rounded]]
    let strokesBefore: Int
    let strokesAfter: Int
}

/// The ink changed by something other than drawing, and was compared with what was reported before.
struct InkComparisonRecord: Encodable {
    let tool: DrawingTool
    let strokes: Int
    let changedPages: [Page.ID]
}

/// A step of the notebook's history undone or redone.
struct HistoryStepRecord: Encodable {
    struct PageStep: Encodable {
        let page: Page.ID
        let strokesBefore: Int
        let strokesAfter: Int
    }

    let pages: [PageStep]

    init(_ changes: [PageInkChange]) {
        pages = changes.map { PageStep(page: $0.pageID, strokesBefore: $0.before.count, strokesAfter: $0.after.count) }
    }
}

private extension UIColor {
    var hexadecimal: String {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        // Ink keeps its light-mode colour on the paper.
        resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return String(format: "#%02X%02X%02X%02X", Int(red * 255), Int(green * 255), Int(blue * 255), Int(alpha * 255))
    }
}
