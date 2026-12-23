import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import LinedRendering

struct PDFTextSearchTests {
    private let fixture: PDFFixture
    private let source: PDFDocumentSource

    init() throws {
        fixture = try PDFFixture()
        let pages = [["Net present", "value"], [], ["The value of a", "résumé"], ["Present day, no net"]]
        let url = fixture.writeDocument(named: "text.pdf", pages: pages.map { lines in
            { context in
                for (index, line) in lines.enumerated() {
                    let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
                    let text = NSAttributedString(string: line, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
                    context.textPosition = CGPoint(x: 10, y: 250 - 16 * index)
                    CTLineDraw(CTLineCreateWithAttributedString(text), context)
                }
            }
        })
        source = try PDFDocumentSource(url: url)
    }

    @Test func findsAPhraseAcrossLinesBeforeItsScatteredWords() async {
        #expect(await source.pages(containing: "net PRESENT  value") == [PDFTextMatch(pageIndex: 0, excerpt: "Net present value")])
        #expect(await source.pages(containing: "present net").map(\.pageIndex) == [0, 3])
        #expect(await source.pages(containing: "value").map(\.pageIndex) == [0, 2])
    }

    @Test func accentsMakeNoDifference() async {
        #expect(await source.pages(containing: "resume").map(\.pageIndex) == [2])
    }

    @Test(arguments: ["", " \n", "derivative"])
    func findsNothing(query: String) async {
        #expect(await source.pages(containing: query).isEmpty)
    }
}
