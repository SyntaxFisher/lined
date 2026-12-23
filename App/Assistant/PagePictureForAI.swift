import CoreGraphics
import Foundation
import LinedRendering
import PencilKit
import UIKit

/// Draws a page, or a passage of it enlarged, as a JPEG for the AI. Callers draw on light paper,
/// whatever the appearance of the app.
nonisolated enum PagePictureForAI {
    private enum Metrics {
        static let passagePixels: CGFloat = 1200
        static let pagePixels: CGFloat = 1500
        /// Small writing does not get clearer beyond this.
        static let largestScale: CGFloat = 5
        static let quality: CGFloat = 0.8
    }

    /// - Parameter passage: The part of the page to show, in page points, or `nil` for all of it.
    @concurrent
    static func jpeg(
        of passage: CGRect? = nil, pageSize: CGSize, background: any PageBackgroundRenderer, drawing: PKDrawing
    ) async -> Data? {
        let pixels = passage.map { min(Metrics.passagePixels, max($0.width, $0.height) * Metrics.largestScale) } ?? Metrics.pagePixels
        let image = await PageThumbnailRenderer.image(
            of: passage, pageSize: pageSize, background: background, drawing: drawing, maxPixelLength: pixels
        )
        return image.flatMap { UIImage(cgImage: $0).jpegData(compressionQuality: Metrics.quality) }
    }
}
