import CoreGraphics
import Foundation
import LinedModel
import Testing
@testable import LinedRendering

struct BlackAndWhitePDFTests {
    private let fixture: PDFFixture

    init() throws {
        fixture = try PDFFixture()
    }

    private func box(_ color: CGColor, width: CGFloat = 60, height: CGFloat = 60) -> (CGContext) -> Void {
        { context in
            context.setFillColor(color)
            context.fill(CGRect(x: 20, y: 20, width: width, height: height))
        }
    }

    private let black = CGColor(gray: 0, alpha: 1)

    @Test func blackAndGreyOnWhiteIsBlackAndWhite() throws {
        let pages = [box(black), box(CGColor(gray: 0.5, alpha: 1)), { _ in }]
        #expect(try PDFDocumentSource(url: fixture.writeDocument(named: "plain.pdf", pages: pages)).looksBlackAndWhite())
    }

    @Test func aLittleColorOnOnePageIsEnoughToKeepTheColors() throws {
        let line = box(CGColor(srgbRed: 0.1, green: 0.2, blue: 0.8, alpha: 1), width: 60, height: 1)
        let pages = Array(repeating: box(black), count: 20) + [line]
        #expect(try !PDFDocumentSource(url: fixture.writeDocument(named: "link.pdf", pages: pages)).looksBlackAndWhite())
    }

    @Test func pagesThatAreDarkAlreadyStayAsTheyAre() throws {
        let slide = box(black, width: 180, height: 280)
        #expect(try !PDFDocumentSource(url: fixture.writeDocument(named: "slides.pdf", pages: [slide])).looksBlackAndWhite())
    }

    @Test func darkPagesExchangeLightAndDarkUpToTheirEdges() throws {
        let url = fixture.writeDocument(named: "plain.pdf", pages: [box(black)])
        let source = try PDFDocumentSource(url: url, isBlackAndWhite: true)
        let page = Page(size: try #require(source.pageSizes.first), background: .pdf(source: PDFSource.ID(), pageIndex: 0))
        #expect(page.paperAppearance(in: .dark) { _ in source } == .dark)
        #expect(page.paperAppearance(in: .light) { _ in source } == .light)

        let region = CGRect(x: 0, y: 0, width: 201, height: 301)
        func render(_ renderer: any PageBackgroundRenderer) throws -> Bitmap {
            Bitmap(try #require(PageRasterizer.image(of: renderer, pageSize: page.size.cgSize, region: region, scale: 1)))
        }
        let dark = try render(page.backgroundRenderer(appearance: .dark) { _ in source })
        let paper = try render(PaperBackgroundRenderer(template: .blank, appearance: .dark)).color(x: 5, y: 5)

        func isPaper(_ color: Bitmap.Color) -> Bool {
            zip([color.red, color.green, color.blue], [paper.red, paper.green, paper.blue]).allSatisfy { abs(Int($0) - Int($1)) <= 2 }
        }
        #expect(isPaper(dark.color(x: 5, y: 5)) && isPaper(dark.color(x: 200, y: 300)) && isPaper(dark.color(x: 200, y: 5)))
        #expect(dark.color(x: 50, y: 250).green > 225)
        // In light mode the PDF is what it was.
        let light = try render(page.backgroundRenderer { _ in source })
        #expect(light.color(x: 5, y: 5) == .white && light.color(x: 50, y: 250) == .init(red: 0, green: 0, blue: 0))
    }
}
