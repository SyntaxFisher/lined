import LinedLayout
import LinedRendering
import PencilKit
import UIKit

/// Renders a picture of a page or a part of it: its background with the ink on top.
nonisolated enum PageThumbnailRenderer {
    /// - Parameters:
    ///   - part: The part of the page to show, in page points, or `nil` for all of it.
    ///   - maxPixelLength: The length of the image's longer side in pixels.
    @concurrent
    static func image(
        of part: CGRect? = nil,
        pageSize: CGSize,
        background: any PageBackgroundRenderer,
        drawing: PKDrawing,
        maxPixelLength: CGFloat
    ) async -> CGImage? {
        let part = part ?? CGRect(origin: .zero, size: pageSize)
        let scale = maxPixelLength / max(part.width, part.height)
        let region = PixelGrid.snapOutward(part, pixelsPerPoint: scale)
        guard let paper = PageRasterizer.image(of: background, pageSize: pageSize, region: region, scale: scale) else {
            return nil
        }
        guard !drawing.strokes.isEmpty else { return paper }

        // PencilKit draws ink in colours that stand out from paper of the current appearance.
        var ink: UIImage?
        UITraitCollection(userInterfaceStyle: background.paperAppearance.interfaceStyle).performAsCurrent {
            ink = drawing.image(from: region, scale: scale)
        }
        let canvas = CGRect(x: 0, y: 0, width: paper.width, height: paper.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(bounds: canvas, format: format).image { _ in
            UIImage(cgImage: paper).draw(in: canvas)
            ink?.draw(in: canvas)
        }.cgImage
    }
}
