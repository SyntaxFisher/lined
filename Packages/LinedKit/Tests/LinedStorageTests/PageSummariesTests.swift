import Foundation
import LinedModel
import Testing
@testable import LinedStorage

struct PageSummariesTests {
    private let directory: TemporaryDirectory
    private let store: NotebookPackageStore
    private let package: NotebookPackage
    private let document: NotebookDocument
    private let id = Notebook.ID()
    private var pdf: Page.ID { document.pages[0].id }
    private var paper: Page.ID { document.pages[1].id }

    /// A page of a PDF, followed by one of paper.
    init() throws {
        directory = try TemporaryDirectory()
        store = NotebookPackageStore(directory: directory.url.appending(path: "Notebooks", directoryHint: .isDirectory))
        var document = try #require(NotebookDocument.pdf(source: PDFSource.ID(), pageSizes: [.a4(.portrait)]))
        document.insert(document.pages[0].successor(), at: 1)
        self.document = document
        package = try store.createPackage(for: id, document: document)
    }

    private func unread(inkOlderThan date: Date = .distantFuture) -> UnreadPages {
        package.unreadPages(of: document, inkOlderThan: date)
    }

    private func read(_ page: Page.ID, text: String = "Limits", at date: Date = .now) throws {
        let hasInk = package.drawingModificationDate(for: page) != nil
        try package.writeSummary(PageSummary(text: text, readAt: date, includesInk: hasInk), for: page)
    }

    @Test func emptyPaperIsNothingToRead() throws {
        #expect(unread().ready == [pdf])
        try read(pdf)
        #expect(unread() == UnreadPages())
        #expect(package.summaries(of: document) == [pdf: "Limits"])
    }

    @Test func aPageIsReadAgainWhenItsInkChanges() throws {
        try read(pdf)
        try package.writeDrawing(Data([1]), for: pdf)
        try package.writeDrawing(Data([1]), for: paper)
        #expect(unread().ready == [pdf, paper])

        let later = Date.now.addingTimeInterval(1)
        try read(pdf, at: later)
        try read(paper, at: later)
        #expect(unread().ready == [])

        try package.writeDrawing(nil, for: pdf)
        #expect(unread().ready == [pdf])
    }

    @Test func freshInkWaits() throws {
        try package.writeDrawing(Data([1]), for: paper)
        let unread = unread(inkOlderThan: .now.addingTimeInterval(-60))
        #expect(unread.ready == [pdf] && unread.hasFreshInk)
    }

    @Test func nothingIsSaidAboutPagesThatAreEmptyByNow() throws {
        try package.writeDrawing(Data([1]), for: paper)
        try read(paper)
        try read(pdf, text: "")
        #expect(package.summaries(of: document) == [paper: "Limits"])
        try package.writeDrawing(nil, for: paper)
        #expect(package.summaries(of: document).isEmpty)
    }

    @Test func aDeletedNotebookDoesNotComeBack() throws {
        try store.deletePackage(for: id)
        #expect(throws: (any Error).self) { try read(pdf) }
        #expect(try store.storedNotebookIDs().isEmpty)
    }
}
