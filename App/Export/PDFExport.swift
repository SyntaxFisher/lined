import CoreGraphics
import Foundation
import LinedInk
import LinedModel
import LinedRendering
import PencilKit
import UIKit

enum PDFExportError: Error {
    case cannotWrite
}

/// Writes pages of a notebook as a PDF, in their own sizes and in the colours they are stored in,
/// whatever appearance the app has.
///
/// Paper, imported PDF pages and the pen's lines go in as vectors, so the PDF is as sharp as the page.
nonisolated enum PDFExport {
    /// - Parameters:
    ///   - pages: The pages in the order they are to have in the PDF.
    ///   - title: The title of the PDF, which its file is named after.
    ///   - drawing: The ink of a page in page points. Asked for page by page, so that a long notebook
    ///     is never in memory as a whole.
    /// - Returns: A temporary file.
    @concurrent
    static func write(
        _ pages: [Page],
        titled title: String,
        pdfSources: [PDFSource.ID: PDFDocumentSource],
        drawing: @Sendable (Page.ID) async -> PKDrawing
    ) async throws -> URL {
        let url = try TemporaryFolder.make().appending(path: "\(fileName(for: title)).pdf", directoryHint: .notDirectory)

        let info = [kCGPDFContextTitle: title, kCGPDFContextCreator: "Lined"] as CFDictionary
        guard let context = CGContext(url as CFURL, mediaBox: nil, info) else { throw PDFExportError.cannotWrite }
        for page in pages {
            let ink = await drawing(page.id)
            autoreleasepool {
                draw(page, background: page.backgroundRenderer { pdfSources[$0] }, ink: ink, in: context)
            }
        }
        context.closePDF()
        return url
    }

    /// A title as the name of a file: without what separates folders, and of a length file systems take.
    static func fileName(for title: String) -> String {
        let name = title
            .components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.newlines).union(.controlCharacters))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
        return name.isEmpty ? "Notebook" : String(name.prefix(80))
    }

    private static func draw(_ page: Page, background: any PageBackgroundRenderer, ink: PKDrawing, in context: CGContext) {
        let size = page.size.cgSize
        var box = CGRect(origin: .zero, size: size)
        context.beginPage(mediaBox: &box)
        // PDF space has its origin at the bottom-left corner; page space at the top-left.
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        background.draw(in: context, pageSize: size)
        draw(ink, pageSize: size, in: context)
        context.endPage()
    }

    // MARK: Ink

    /// Draws the strokes in their order. Those that are not even lines, which other apps leave on the
    /// pasteboard, are drawn by PencilKit as pictures.
    private static func draw(_ ink: PKDrawing, pageSize: CGSize, in context: CGContext) {
        var uneven: [PKStroke] = []
        func drawUneven() {
            guard !uneven.isEmpty else { return }
            drawPicture(of: PKDrawing(strokes: uneven), pageSize: pageSize, in: context)
            uneven.removeAll()
        }
        for stroke in ink.strokes {
            if let line = EvenLine(stroke) {
                drawUneven()
                line.draw(in: context)
            } else {
                uneven.append(stroke)
            }
        }
        drawUneven()
    }

    private static func drawPicture(of ink: PKDrawing, pageSize: CGSize, in context: CGContext) {
        let area = ink.bounds.intersection(CGRect(origin: .zero, size: pageSize))
        guard !area.isEmpty else { return }
        var picture: CGImage?
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            picture = ink.image(from: area, scale: 4).cgImage
        }
        guard let picture else { return }
        context.saveGState()
        defer { context.restoreGState() }
        // Core Graphics draws pictures upright only where y points up.
        context.translateBy(x: area.minX, y: area.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(picture, in: CGRect(origin: .zero, size: area.size))
    }
}

/// A stroke that is the same width all along, as the pen draws it, and can be drawn as a line.
private nonisolated struct EvenLine {
    let stroke: PKStroke
    let points: [PKStrokePoint]
    /// In the coordinates of the stroke's path.
    let width: CGFloat

    init?(_ stroke: PKStroke) {
        guard stroke.ink.inkType == .monoline else { return nil }
        points = Array(stroke.path)
        guard let size = points.first?.size.width,
              points.allSatisfy({ abs($0.size.width - size) < 0.01 && abs($0.size.height - size) < 0.01 && $0.opacity == 1 })
        else { return nil }
        self.stroke = stroke
        width = PKStroke.lineWidth(forPointSize: size)
    }

    func draw(in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(stroke.transform)
        if let mask = stroke.mask {
            context.addPath(mask.cgPath)
            context.clip(using: mask.usesEvenOddFillRule ? .evenOdd : .winding)
        }
        context.setStrokeColor(stroke.ink.color.cgColor)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addPath(.uniformCubicSpline(controlPoints: points.map(\.location)))
        context.strokePath()
    }
}
