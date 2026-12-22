import CoreGraphics
import LinedModel
import LinedRendering
import PencilKit
import UIKit

/// What the AI gets to see of a circled passage: the passage itself and its page, as JPEGs. Both look
/// as on light paper, whatever the appearance of the app.
nonisolated struct PassagePictures: Sendable {
    let region: Data
    let page: Data

    private enum Metrics {
        static let regionPixels: CGFloat = 1200
        static let pagePixels: CGFloat = 1500
        /// Small writing does not get clearer beyond this.
        static let largestScale: CGFloat = 5
        static let quality: CGFloat = 0.8
    }

    @concurrent
    static func make(
        of region: CGRect, pageSize: CGSize, background: any PageBackgroundRenderer, drawing: PKDrawing
    ) async -> PassagePictures? {
        let regionPixels = min(Metrics.regionPixels, max(region.width, region.height) * Metrics.largestScale)
        guard let passage = await PageThumbnailRenderer.image(
            of: region, pageSize: pageSize, background: background, drawing: drawing, maxPixelLength: regionPixels
        ), let page = await PageThumbnailRenderer.image(
            pageSize: pageSize, background: background, drawing: drawing, maxPixelLength: Metrics.pagePixels
        ), let passageData = UIImage(cgImage: passage).jpegData(compressionQuality: Metrics.quality),
        let pageData = UIImage(cgImage: page).jpegData(compressionQuality: Metrics.quality)
        else { return nil }
        return PassagePictures(region: passageData, page: pageData)
    }
}
