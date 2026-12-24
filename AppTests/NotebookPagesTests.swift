import LinedAssistant
import LinedModel
import LinedRendering
import LinedStorage
import PDFKit
import PencilKit
import Testing
import UIKit
@testable import Lined

/// Copying, deleting and exporting pages of notebooks on disk.
@MainActor
final class NotebookPagesTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "NotebookPagesTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private var packages: NotebookPackageStore { NotebookPackageStore(directory: directory.appending(path: "Notebooks", directoryHint: .isDirectory)) }

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func line(at y: CGFloat, color: UIColor = InkColor.black.uiColor, width: CGFloat = 4) -> PKStroke {
        let line = PKStroke.line(from: CGPoint(x: 100, y: y), to: CGPoint(x: 300, y: y + 40), width: width)
        return PKStroke(ink: PKInk(.monoline, color: color), path: line.path)
    }

    /// A PDF of two pages, 400 by 600, that say which page they are.
    private func writePDF() throws -> URL {
        let url = directory.appending(path: "slides.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 600)).writePDF(to: url) { context in
            for number in 1...2 {
                context.beginPage()
                ("Slide \(number)" as NSString).draw(at: CGPoint(x: 40, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 30)])
            }
        }
        return url
    }

    /// A page of squared paper with a line, followed by the two pages of a PDF, the second with a line.
    private func makeNotebook() async throws -> NotebookSession {
        let id = Notebook.ID()
        let source = PDFSource.ID()
        let paper = Page(size: .a4(.portrait), background: .paper(.squared))
        let slides = Page.pages(of: source, sizes: [PageSize(width: 400, height: 600), PageSize(width: 400, height: 600)])
        let document = try #require(NotebookDocument(pages: [paper] + slides))
        let package = try packages.createPackage(for: id, document: document, pdfSources: [source: writePDF()])
        try package.writeDrawing(PKDrawing(strokes: [line(at: 200)]).dataRepresentation(), for: paper.id)
        try package.writeDrawing(PKDrawing(strokes: [line(at: 300)]).dataRepresentation(), for: slides[1].id)
        return try await NotebookSession.open(id, in: packages) {}
    }

    @Test func exportsAllPagesInTheirSizesWithTheirText() async throws {
        let session = try await makeNotebook()

        let url = try await session.exportPDF(titled: "Week 1/2: Graphs")

        #expect(url.lastPathComponent == "Week 1-2- Graphs.pdf")
        let pdf = try #require(PDFDocument(url: url))
        #expect(pdf.pageCount == 3)
        #expect((0..<3).map { pdf.page(at: $0)!.bounds(for: .mediaBox).size } == session.pages.map(\.size.cgSize))
        #expect(pdf.page(at: 2)?.string?.contains("Slide 2") == true)
        #expect(pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "Week 1/2: Graphs")
    }

    @Test func theAISeesThePagesItAsksFor() async throws {
        let session = try await makeNotebook()
        let result = await session.lookUp(AssistantCall(id: "a", request: .viewPages([3, 9, 1])))
        let sent = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(result)) as? [String: Any])
        let pages = try #require(sent["pages"] as? [[String: Any]])
        #expect(pages.map { $0["page"] as? Int } == [3, 1])
        #expect((sent["text"] as? String)?.contains("Not shown: 9. The notebook has pages 1 to 3") == true)
    }

    @Test func theAISearchesThePrintedText() async throws {
        let session = try await makeNotebook()
        #expect(await session.lookUp(AssistantCall(id: "a", request: .search("slide 2")))
            == AssistantCallResult(call: AssistantCall(id: "a", request: .unknown), text: """
            Page 3: Slide 2
            Handwritten pages without a summary, which are not searched: 1.
            """))
    }

    @Test func pageNumbersInARowAreWrittenTogether() {
        #expect(PageRanges.description(of: [1, 2, 3, 7, 9, 10]) == "1-3, 7, 9-10")
        #expect(PageRanges.description(of: []) == "")
    }

    @Test func exportsOnlyTheChosenPagesInTheirOrder() async throws {
        let session = try await makeNotebook()

        let url = try await session.exportPDF(of: [session.pages[2].id, session.pages[1].id], titled: "Slides")

        let pdf = try #require(PDFDocument(url: url))
        #expect((0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) } == ["Slide 1", "Slide 2"])
    }

    /// The lines of the PDF are drawn as vectors here and must look like the ink that PencilKit draws.
    @Test func exportedInkLooksLikeTheInkOnThePage() async throws {
        let page = Page(size: PageSize(width: 400, height: 400), background: .paper(.blank))
        let curve = PKStroke.through((0...30).map { CGPoint(x: 60 + CGFloat($0) * 9, y: 200 + 90 * sin(CGFloat($0) / 4)) }, width: 5)
        let wave = PKStroke(ink: PKInk(.monoline, color: .black), path: curve.path)
        let cut = try #require(PKStroke(ink: PKInk(.monoline, color: .black), path: curve.path, transform: CGAffineTransform(scaleX: 0.8, y: 0.8).translatedBy(x: 0, y: 160))
            .clipped(to: CGRect(x: 0, y: 0, width: 200, height: 400)))
        let marker = PKStroke(ink: PKInk(.marker, color: .black), path: PKStroke.line(from: CGPoint(x: 60, y: 40), to: CGPoint(x: 300, y: 60), width: 20).path)
        let drawing = PKDrawing(strokes: [wave, cut, marker])

        // Paper is white in the PDF even where the app is dark.
        let url = try await PDFExport.write([page], titled: "Ink", pdfSources: [:]) { _ in drawing }

        let source = try PDFDocumentSource(url: url)
        let size = page.size.cgSize
        let bounds = CGRect(origin: .zero, size: size)
        let renderer = try #require(source.renderer(forPageAt: 0))
        let exported = try #require(PageRasterizer.image(of: renderer, pageSize: size, region: bounds, scale: 2))
        let picture = await PageThumbnailRenderer.image(
            pageSize: size, background: PaperBackgroundRenderer(template: .blank), drawing: drawing, maxPixelLength: 800
        )
        let expected = try #require(picture)
        let (inked, different) = compare(exported, expected)
        #expect(inked > 5_000)
        #expect(different < inked / 50, "\(different) of \(inked) pixels differ")
    }

    /// How many pixels of the second picture are dark, and how many differ by much from the first.
    private func compare(_ first: CGImage, _ second: CGImage) -> (inked: Int, different: Int) {
        func gray(_ image: CGImage) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: 800 * 800)
            let context = CGContext(
                data: &bytes, width: 800, height: 800, bitsPerComponent: 8, bytesPerRow: 800,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            )!
            context.draw(image, in: CGRect(x: 0, y: 0, width: 800, height: 800))
            return bytes
        }
        let (a, b) = (gray(first), gray(second))
        return (b.count { $0 < 128 }, zip(a, b).count { abs(Int($0) - Int($1)) > 110 })
    }

    @Test func pastedPagesHaveInkOfTheirOwnAndBringTheirPDFAlong() async throws {
        let session = try await makeNotebook()
        let other = Notebook.ID()
        try packages.createPackage(for: other, document: .paper(.lined, size: .a4(.portrait)))
        let target = try await NotebookSession.open(other, in: packages) {}

        let copied = try await session.copyPages([session.pages[0].id, session.pages[2].id])
        // What happens to the original afterwards does not matter.
        try packages.deletePackage(for: session.notebookID)
        await target.pastePages(copied)
        await target.pastePages(copied, placement: .atEnd)

        #expect(target.failureMessage == nil)
        #expect(target.pages.count == 5 && Set(target.pages.map(\.id)).count == 5)
        #expect(target.pages[1].background == .paper(.squared) && target.pages[2].size == PageSize(width: 400, height: 600))
        let first = await target.drawing(of: target.pages[2].id).strokes
        let second = await target.drawing(of: target.pages[4].id).strokes
        #expect(first.count == 1 && second.count == 1 && first[0].id != second[0].id)

        let reopened = try await NotebookSession.open(other, in: packages) {}
        #expect(reopened.pages == target.pages)
        let exported = try await reopened.exportPDF(titled: "Pasted")
        let pdf = try #require(PDFDocument(url: exported))
        #expect(pdf.page(at: 4)?.string?.contains("Slide 2") == true)
    }

    @Test func aPDFPageCanBeCutAndPastedBack() async throws {
        let session = try await makeNotebook()
        let slides = Set(session.pages[1...].map(\.id))

        let copied = try await session.copyPages(slides)
        await session.deletePages(slides)
        #expect(session.pages.count == 1)
        await session.pastePages(copied, placement: .after(session.pages[0].id))

        let exported = try await session.exportPDF(titled: "Back")
        let pdf = try #require(PDFDocument(url: exported))
        #expect(pdf.pageCount == 3 && pdf.page(at: 1)?.string?.contains("Slide 1") == true)
    }

    @Test func aBlackAndWhitePDFIsDarkInDarkModeAndExportsAsItWas() async throws {
        let session = try await makeNotebook()
        let slide = session.pages[1]
        #expect(session.paperAppearance(of: slide, in: .dark) == .dark)
        #expect(session.paperAppearance(of: slide, in: .light) == .light)
        let dark = try #require(await session.thumbnail(for: slide, appearance: .dark))
        #expect(compare(dark, dark).inked > 800 * 800 / 2)

        let url = try await session.exportPDF(titled: "Light")
        let exported = try PDFDocumentSource(url: url)
        let page = try #require(exported.renderer(forPageAt: 1))
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 600)
        let light = try #require(PageRasterizer.image(of: page, pageSize: bounds.size, region: bounds, scale: 1))
        #expect(compare(light, light).inked < 800 * 800 / 10)
    }

    @Test func deletingAllPagesIsRefused() async throws {
        let session = try await makeNotebook()
        await session.deletePages(Set(session.pages.map(\.id)))
        #expect(session.pages.count == 3)
    }

    @Test func fileNamesAreSafe() {
        #expect(PDFExport.fileName(for: "../a/b") == "-a-b")
        #expect(PDFExport.fileName(for: "  ") == "Notebook")
        #expect(PDFExport.fileName(for: String(repeating: "x", count: 300)).count == 80)
    }
}
