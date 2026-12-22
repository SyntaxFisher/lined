import CoreGraphics
import Foundation
import Synchronization

extension PDFDocumentSource {
    private enum Detection {
        /// The longer side of the pictures the pages are looked at in, in pixels.
        static let pictureLength: CGFloat = 600
        /// How far the channels of a pixel lie apart at least where there is colour. Scans and
        /// compressed pictures of black print are off by less.
        static let colorfulness: UInt8 = 24
        /// So few pixels of colour are an artefact.
        static let toleratedPixels = 3
        /// What counts as paper, and how much of a page it must cover: a page that is dark already, or
        /// a photo, would look wrong with light and dark exchanged.
        static let paperBrightness: UInt8 = 200
        static let paperShare = 0.6
    }

    /// Whether every page is black, grey and white on a light ground. Looks at all pages until one is
    /// not, which takes a while for a long PDF.
    public func looksBlackAndWhite() -> Bool {
        let hasFailed = Atomic(false)
        DispatchQueue.concurrentPerform(iterations: pageCount) { index in
            guard !hasFailed.load(ordering: .relaxed) else { return }
            let isBlackAndWhite = autoreleasepool { looksBlackAndWhite(pageAt: index) }
            if !isBlackAndWhite {
                hasFailed.store(true, ordering: .relaxed)
            }
        }
        return !hasFailed.load(ordering: .relaxed)
    }

    private func looksBlackAndWhite(pageAt index: Int) -> Bool {
        guard let renderer = renderer(forPageAt: index) as? PDFPageBackgroundRenderer else { return false }
        let size = PDFPageBackgroundRenderer.displaySize(of: renderer.page)
        guard size.width > 0, size.height > 0 else { return false }
        let scale = Detection.pictureLength / max(size.width, size.height)
        guard let picture = PageRasterizer.image(of: renderer, pageSize: size, region: CGRect(origin: .zero, size: size), scale: scale),
              let data = picture.dataProvider?.data, let bytes = CFDataGetBytePtr(data)
        else { return false }

        var colored = 0
        var paper = 0
        for row in 0..<picture.height {
            for column in 0..<picture.width {
                let pixel = bytes + row * picture.bytesPerRow + column * 4
                let low = min(pixel[0], pixel[1], pixel[2])
                if max(pixel[0], pixel[1], pixel[2]) - low > Detection.colorfulness { colored += 1 }
                if low >= Detection.paperBrightness { paper += 1 }
            }
            if colored > Detection.toleratedPixels { return false }
        }
        return Double(paper) >= Detection.paperShare * Double(picture.width * picture.height)
    }
}
