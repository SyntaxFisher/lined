import LinedInk
import LinedModel
import LinedRendering
import PencilKit

/// A change to a page's ink as PencilKit draws it.
typealias PageInkChange = InkChange<Page.ID, PKStroke>

nonisolated extension PKStroke: @retroactive InkStroke {
    public var start: CGPoint {
        guard let mask else {
            return path.first?.location.applying(transform) ?? renderBounds.origin
        }
        let visible = path.first { mask.contains($0.location) }?.location ?? CGPoint(x: mask.bounds.midX, y: mask.bounds.midY)
        return visible.applying(transform)
    }

    public var bounds: CGRect { renderBounds }

    public func applying(_ transform: CGAffineTransform) -> PKStroke {
        var stroke = self
        stroke.transform = self.transform.concatenating(transform)
        return stroke
    }

    /// A stroke is cut with its mask, which PencilKit keeps in the coordinates of the stroke's path.
    /// The rest of the stroke still has the whole path, and starts where its path enters the mask.
    ///
    /// The cut stroke is a new stroke with an identity of its own: a canvas draws a stroke it
    /// already shows again only when the stroke's identity changes.
    public func clipped(to rect: CGRect) -> PKStroke? {
        guard draws(in: rect) else { return nil }
        let page = UIBezierPath(rect: rect)
        page.apply(transform.inverted())
        var clip = page.cgPath.intersection(lineArea)
        if let mask {
            clip = clip.intersection(mask.cgPath)
        }
        guard !clip.isEmpty else { return nil }
        return PKStroke(ink: ink, path: path, transform: transform, mask: UIBezierPath(cgPath: clip), randomSeed: randomSeed)
    }

    /// The area the line of the stroke covers, with room to spare, in the coordinates of its path.
    private var lineArea: CGPath {
        let points = Array(path.interpolatedPoints(by: .distance(2)))
        let width = points.map { max($0.size.width, $0.size.height) }.max() ?? 0
        let line = CGMutablePath()
        line.addLines(between: points.map(\.location))
        if let only = points.first, points.count == 1 {
            line.addLine(to: CGPoint(x: only.location.x + 0.01, y: only.location.y))
        }
        return line.copy(strokingWithWidth: width * 2 + 4, lineCap: .round, lineJoin: .round, miterLimit: 1)
    }

    /// Whether the line of the stroke comes within its own width of `rect`.
    private func draws(in rect: CGRect) -> Bool {
        path.interpolatedPoints(by: .distance(2)).contains { point in
            let reach = max(point.size.width, point.size.height) / 2
            return rect.insetBy(dx: -reach, dy: -reach).contains(point.location.applying(transform))
        }
    }

    public func fingerprint(into hasher: inout Hasher, onPage page: CGAffineTransform) {
        let transformOnPage = transform.concatenating(page.inverted())
        hasher.combine(id)
        hasher.combine(path.count)
        hasher.combine(ink.inkType.rawValue)
        hasher.combine(ink.color.cgColor.components)
        for point in [path.first, path.last] {
            guard let point else { continue }
            InkFingerprint.combine(point.location.applying(transformOnPage), into: &hasher)
        }
        for value in [transformOnPage.a, transformOnPage.b, transformOnPage.c, transformOnPage.d] {
            hasher.combine((value * 1_000_000).rounded())
        }
        // A stroke cut at the edge of a page keeps its path and differs in its mask.
        mask?.cgPath.applyWithBlock { element in
            let pointCount = switch element.pointee.type {
            case .moveToPoint, .addLineToPoint: 1
            case .addQuadCurveToPoint: 2
            case .addCurveToPoint: 3
            default: 0
            }
            hasher.combine(element.pointee.type.rawValue)
            for index in 0..<pointCount {
                InkFingerprint.combine(element.pointee.points[index], into: &hasher)
            }
        }
    }
}

extension PKStroke {
    /// The stroke that draws a shape with an even line.
    ///
    /// - Parameters:
    ///   - pointSize: The size of the stroke's points, as for `init(splineControlPoints:ink:pointSize:)`.
    ///   - pointSpacing: How far apart the points of the stroke's path lie at most.
    init(_ shape: RecognizedShape, ink: PKInk, pointSize: CGFloat, pointSpacing: CGFloat) {
        self.init(splineControlPoints: shape.splineControlPoints(spacing: pointSpacing), ink: ink, pointSize: pointSize)
    }

    /// The stroke that draws a uniform cubic spline with an even line.
    ///
    /// - Parameter pointSize: The size of the stroke's points. PencilKit keeps a point two wider than
    ///   the tool that drew it, and draws a line twice as wide as the size exceeds two.
    init(splineControlPoints: [CGPoint], ink: PKInk, pointSize: CGFloat) {
        let points = splineControlPoints.enumerated().map { index, location in
            PKStrokePoint(
                location: location,
                timeOffset: TimeInterval(index) * 0.005,
                size: CGSize(width: pointSize, height: pointSize),
                opacity: 1,
                force: 0,
                azimuth: 0,
                altitude: .pi / 2,
                secondaryScale: 0.32
            )
        }
        self.init(ink: ink, path: PKStrokePath(controlPoints: points, creationDate: Date()))
    }

    /// The shape the stroke draws, in the coordinates of its drawing, if it was made from a shape
    /// and is still whole.
    var shape: RecognizedShape? {
        guard mask == nil else { return nil }
        return RecognizedShape(splineControlPoints: path.map { $0.location.applying(transform) })
    }

    /// The size a point needs in the coordinates of the drawing to draw a line as wide as this stroke's.
    var pointSizeInDrawing: CGFloat {
        let scale = sqrt(abs(transform.a * transform.d - transform.b * transform.c))
        return 2 + scale * ((path.first?.size.width ?? 2) - 2)
    }

    /// How wide the stroke's line is in the coordinates of its drawing.
    var lineWidthInDrawing: CGFloat { Self.lineWidth(forPointSize: pointSizeInDrawing) }

    /// How wide PencilKit draws an even line through points of a size.
    nonisolated static func lineWidth(forPointSize size: CGFloat) -> CGFloat { 2 * (size - 2) }

    /// The same stroke as a new one with an identity of its own.
    nonisolated var duplicate: PKStroke { withInk(ink) }

    /// The stroke in the colour that PencilKit shows its own colour in on paper of the other
    /// appearance. Doing it twice gives the first colour back.
    nonisolated var withColorForOtherAppearance: PKStroke {
        withInk(PKInk(ink.inkType, color: ink.color.forOtherAppearance))
    }

    /// A canvas draws a stroke again only when its identity changes, so this is a new stroke.
    private nonisolated func withInk(_ ink: PKInk) -> PKStroke {
        PKStroke(ink: ink, path: path, transform: transform, mask: mask, randomSeed: randomSeed)
    }

    /// The points of the stroke's path where its line shows, in the coordinates of its drawing.
    var shownPoints: [CGPoint] {
        let points = path.map(\.location)
        let shown = mask.map { mask in points.filter { mask.cgPath.contains($0) } } ?? points
        return shown.map { $0.applying(transform) }
    }
}

extension ToolSettings {
    /// The tool as PencilKit applies it on a canvas that draws in document points, or `nil` for the
    /// eraser, which the canvas works itself.
    ///
    /// - Parameters:
    ///   - documentScale: Document points per page point. The settings give widths in page points.
    ///   - color: The colour the canvas is to draw in, if not the pen's own.
    func pencilKitTool(documentScale: CGFloat, color: UIColor? = nil) -> (any PKTool)? {
        switch tool {
        case .pen:
            PKInkingTool(
                .monoline,
                color: color ?? penColor.uiColor,
                width: PKInkingTool.InkType.monoline.validWidthRange.clamping(penLineWidth * documentScale)
            )
        case .eraser, .explain:
            nil
        case .lasso:
            PKLassoTool()
        }
    }
}

extension DrawingTool {
    /// Whether PencilKit handles the tool. The canvas handles the others itself.
    var isPencilKitTool: Bool { self == .pen || self == .lasso }
}

extension InkColor {
    var uiColor: UIColor {
        let (red, green, blue) = components
        return UIColor(red: red, green: green, blue: blue, alpha: 1)
    }

    /// The colour as ink of it shows on the paper.
    func uiColor(on paper: PaperAppearance) -> UIColor {
        paper == .dark ? uiColor.forOtherAppearance : uiColor
    }
}

extension UIColor {
    /// How PencilKit shows ink of this colour where the appearance is dark. The hue stays and light
    /// and dark change places, so the same conversion leads back.
    nonisolated var forOtherAppearance: UIColor {
        PKInkingTool.convertColor(self, from: .light, to: .dark)
    }
}

extension PKInk {
    /// Whether this is a colour of the pen as converted for the other appearance, or `nil` for a
    /// colour that is not the pen's.
    var isConvertedPenColor: Bool? {
        if InkColor.allCases.contains(where: { color.isNearly($0.uiColor) }) { return false }
        if InkColor.allCases.contains(where: { color.isNearly($0.uiColor.forOtherAppearance) }) { return true }
        return nil
    }
}

private extension UIColor {
    func isNearly(_ other: UIColor) -> Bool {
        func components(_ color: UIColor) -> [CGFloat] {
            var (red, green, blue, alpha) = (CGFloat.zero, CGFloat.zero, CGFloat.zero, CGFloat.zero)
            color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            return [red, green, blue, alpha]
        }
        return zip(components(self), components(other)).allSatisfy { abs($0 - $1) < 0.002 }
    }
}

extension PaperAppearance {
    /// The interface style in which PencilKit draws ink for this paper.
    nonisolated var interfaceStyle: UIUserInterfaceStyle { self == .dark ? .dark : .light }
}

private extension ClosedRange<CGFloat> {
    func clamping(_ value: Double) -> CGFloat {
        Swift.min(Swift.max(CGFloat(value), lowerBound), upperBound)
    }
}
