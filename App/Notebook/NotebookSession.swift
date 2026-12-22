import LinedInk
import LinedModel
import LinedRendering
import LinedStorage
import Observation
import PencilKit
import UIKit

/// An open notebook: its pages, their ink, and the undo history across them.
@Observable
final class NotebookSession: NotebookHistory {
    let notebookID: Notebook.ID
    private(set) var document: NotebookDocument
    private(set) var currentPageIndex: Int
    private(set) var canUndo = false
    private(set) var canRedo = false
    /// Counts the changes to each page's ink, so that pictures of a page know when they are outdated.
    private(set) var inkRevisions: [Page.ID: Int] = [:]
    var failureMessage: String?
    var importFailureMessage: String?
    private(set) var isImporting = false

    /// Passes the system's undo gestures and keyboard shortcuts on to the notebook's history.
    @ObservationIgnored let undoManager = NotebookUndoManager()

    @ObservationIgnored private let files: NotebookFiles
    @ObservationIgnored private let ink: PageInkStore
    @ObservationIgnored private var pdfSources: [PDFSource.ID: PDFDocumentSource]
    @ObservationIgnored private let onContentChange: () -> Void
    @ObservationIgnored private let thumbnails = NSCache<NSString, CGImage>()
    @ObservationIgnored private weak var canvas: (any PagedCanvasControlling)?
    @ObservationIgnored private var history = InkHistory<Page.ID, PKStroke>()
    @ObservationIgnored private var savedViewState: NotebookViewState

    var pages: [Page] { document.pages }

    var currentPage: Page { pages[min(currentPageIndex, pages.count - 1)] }

    /// - Parameter onContentChange: Called whenever a change to the notebook has reached the disk.
    static func open(
        _ notebookID: Notebook.ID,
        in packages: NotebookPackageStore,
        onContentChange: @escaping () -> Void
    ) async throws -> NotebookSession {
        let files = NotebookFiles(package: packages.package(for: notebookID))
        let document = try await files.readDocument()
        return NotebookSession(
            notebookID: notebookID,
            document: document,
            viewState: await files.readViewState(),
            pdfSources: await files.openPDFSources(of: document),
            files: files,
            onContentChange: onContentChange
        )
    }

    private init(
        notebookID: Notebook.ID,
        document: NotebookDocument,
        viewState: NotebookViewState,
        pdfSources: [PDFSource.ID: PDFDocumentSource],
        files: NotebookFiles,
        onContentChange: @escaping () -> Void
    ) {
        self.notebookID = notebookID
        self.document = document
        self.pdfSources = pdfSources
        self.files = files
        self.onContentChange = onContentChange
        savedViewState = viewState
        currentPageIndex = viewState.lastViewedPageID.flatMap(document.index(of:)) ?? 0
        ink = PageInkStore(files: files)
        ink.onSave = onContentChange
        ink.onSaveFailure = { [weak self] error in
            self?.failureMessage = ErrorMessage.text(for: error)
        }
        undoManager.history = self
    }

    /// Connects the canvas that shows this notebook and opens it where the reader left off.
    /// The pages appear at once; the canvas asks for their ink as they come near.
    func attach(_ canvas: any PagedCanvasControlling) {
        self.canvas = canvas
        canvas.setPages(pages)
        canvas.scroll(to: currentPage.id, animated: false)
    }

    func showPage(_ pageID: Page.ID) {
        canvas?.scroll(to: pageID, animated: false)
    }

    /// Brings the disk up to date with the ink and the place the reader is at.
    func save() async {
        canvas?.reportPendingInk()
        await ink.save()
        let viewState = NotebookViewState(lastViewedPageID: currentPage.id)
        guard viewState != savedViewState else { return }
        savedViewState = viewState
        await files.writeViewState(viewState)
    }

    // MARK: Pages

    /// Where new pages go.
    enum PagePlacement {
        case afterCurrentPage
        case after(Page.ID)
        case atEnd
    }

    /// The page that new pages at `placement` follow, whose size a new page of paper takes.
    func pageBefore(_ placement: PagePlacement) -> Page {
        pages[insertionIndex(for: placement) - 1]
    }

    private func insertionIndex(for placement: PagePlacement) -> Int {
        switch placement {
        case .afterCurrentPage: min(currentPageIndex, pages.count - 1) + 1
        case .after(let pageID): (document.index(of: pageID) ?? pages.count - 1) + 1
        case .atEnd: pages.count
        }
    }

    /// Adds a page of paper, on the given paper or else on that of the page before it.
    func addPage(template: PaperTemplate? = nil, placement: PagePlacement = .afterCurrentPage) async {
        let page = pageBefore(placement).successor(template: template)
        var updated = document
        updated.insert(page, at: insertionIndex(for: placement))
        await apply(updated)
        canvas?.scroll(to: page.id, animated: true)
    }

    /// Inserts the pages of each PDF, in the order the PDFs are given, and shows the first of them.
    /// A PDF that cannot be imported is reported and left out.
    func importPDFs(from urls: [URL], placement: PagePlacement = .afterCurrentPage) async {
        isImporting = true
        defer { isImporting = false }
        var imported: [Page] = []
        for url in urls {
            do {
                let (id, source, sizes) = try await files.importPDF(from: url)
                pdfSources[id] = source
                imported += Page.pages(of: id, sizes: sizes)
            } catch {
                importFailureMessage = ErrorMessage.text(for: error)
            }
        }
        guard let first = imported.first else { return }
        var updated = document
        updated.insert(imported, at: insertionIndex(for: placement))
        await apply(updated)
        canvas?.scroll(to: first.id, animated: true)
    }

    /// Moves the pages in front of `successor`, or to the end when it is `nil`. The reader stays on their page.
    func movePages(_ pageIDs: [Page.ID], before successor: Page.ID?) async {
        let readerPageID = currentPage.id
        var updated = document
        updated.movePages(pageIDs, before: successor)
        guard updated != document else { return }
        await apply(updated)
        currentPageIndex = updated.index(of: readerPageID) ?? currentPageIndex
    }

    /// Deletes the pages for good. At least one page has to remain.
    func deletePages(_ pageIDs: Set<Page.ID>) async {
        var updated = document
        guard (try? updated.removePages(pageIDs)) != nil else { return }
        await apply(updated)
        // Pages may have been added while the document was written.
        pdfSources = pdfSources.filter { document.referencedPDFSources.contains($0.key) }
        try? await files.removeUnreferencedResources(keeping: document)
    }

    /// The pages as they are now, in the order of the notebook, for pasting them here or elsewhere.
    func copyPages(_ pageIDs: Set<Page.ID>) async throws -> CopiedPages {
        canvas?.reportPendingInk()
        var items: [CopiedPages.Item] = []
        var sources: Set<PDFSource.ID> = []
        for page in pages where pageIDs.contains(page.id) {
            items.append(CopiedPages.Item(size: page.size, background: page.background, drawing: await ink.drawing(for: page.id)))
            if case .pdf(let source, _) = page.background { sources.insert(source) }
        }
        return CopiedPages(items: items, pdfSources: try await files.copyPDFSources(sources))
    }

    /// Adds copies of the pages with ink of their own, and shows the first of them.
    func pastePages(_ copied: CopiedPages, placement: PagePlacement = .afterCurrentPage) async {
        do {
            for (id, url) in copied.pdfSources where pdfSources[id] == nil {
                pdfSources[id] = try await files.addPDFSource(id, copying: url)
            }
            var pasted: [Page] = []
            for item in copied.items {
                let page = Page(size: item.size, background: item.background)
                try await files.saveDrawing(PKDrawing(strokes: item.drawing.strokes.map(\.duplicate)), for: page.id)
                pasted.append(page)
            }
            guard let first = pasted.first else { return }
            var updated = document
            updated.insert(pasted, at: insertionIndex(for: placement))
            await apply(updated)
            canvas?.scroll(to: first.id, animated: true)
        } catch {
            failureMessage = ErrorMessage.text(for: error)
        }
    }

    // MARK: Export

    /// Writes the pages, or the whole notebook, to a temporary PDF with everything that was drawn so far.
    func exportPDF(of pageIDs: Set<Page.ID>? = nil, titled title: String) async throws -> URL {
        canvas?.reportPendingInk()
        let exported = pages.filter { pageIDs?.contains($0.id) ?? true }
        return try await PDFExport.write(exported, titled: title, pdfSources: pdfSources) { [ink] pageID in
            await ink.drawing(for: pageID)
        }
    }

    private func apply(_ updated: NotebookDocument) async {
        let removed = Set(pages.map(\.id)).subtracting(updated.pages.map(\.id))
        document = updated
        currentPageIndex = min(currentPageIndex, updated.pages.count - 1)
        canvas?.setPages(updated.pages)
        removed.forEach(ink.discard)
        history.forget(removed)
        refreshUndoAvailability()
        do {
            try await files.writeDocument(updated)
            onContentChange()
        } catch {
            failureMessage = ErrorMessage.text(for: error)
        }
    }

    // MARK: Ink

    private func take(_ changes: [PageInkChange]) {
        for change in changes {
            ink.setStrokes(change.after, for: change.pageID)
            inkRevisions[change.pageID, default: 0] += 1
        }
    }

    /// Puts ink back as a step of the history says, in the store and on the canvas.
    private func restore(_ changes: [PageInkChange]) {
        take(changes)
        for change in changes {
            canvas?.setInk(change.after, for: change.pageID)
        }
        if let pageID = changes.first?.pageID {
            canvas?.reveal(pageID)
        }
        refreshUndoAvailability()
    }

    // MARK: Undo

    func undo() {
        canvas?.reportPendingInk()
        if let changes = history.undo() {
            DiagnosticsLog.shared?.record("undo", HistoryStepRecord(changes))
            restore(changes)
        }
    }

    func redo() {
        canvas?.reportPendingInk()
        if let changes = history.redo() {
            DiagnosticsLog.shared?.record("redo", HistoryStepRecord(changes))
            restore(changes)
        }
    }

    private func refreshUndoAvailability() {
        if canUndo != history.canUndo { canUndo = history.canUndo }
        if canRedo != history.canRedo { canRedo = history.canRedo }
    }

    // MARK: Explaining

    /// Pictures of a circled passage with everything that was drawn so far, for the AI.
    func pictures(of passage: CircledPassage) async -> PassagePictures? {
        canvas?.reportPendingInk()
        guard let index = document.index(of: passage.pageID) else { return nil }
        let page = pages[index]
        return await PassagePictures.make(
            of: passage.region, pageSize: page.size.cgSize,
            background: backgroundRenderer(for: page, appearance: .light), drawing: await ink.drawing(for: page.id)
        )
    }

    // MARK: Diagnostics

    /// What the canvas shows, with all that was drawn reported first.
    func canvasSnapshotForDiagnostics() -> CanvasSnapshot? {
        canvas?.reportPendingInk()
        return canvas?.diagnosticsSnapshot()
    }

    /// The ink of a page, in page points.
    func drawing(of pageID: Page.ID) async -> PKDrawing {
        await ink.drawing(for: pageID)
    }

    // MARK: Thumbnails

    /// - Parameter appearance: How paper looks where the picture is shown.
    func thumbnail(for page: Page, appearance: PaperAppearance) async -> CGImage? {
        let paper = paperAppearance(of: page, in: appearance)
        let key = "\(page.id)#\(inkRevisions[page.id, default: 0])#\(paper)" as NSString
        if let cached = thumbnails.object(forKey: key) { return cached }
        let image = await PageThumbnailRenderer.image(
            pageSize: page.size.cgSize,
            background: backgroundRenderer(for: page, appearance: paper),
            drawing: await ink.drawing(for: page.id),
            maxPixelLength: 480
        )
        if let image {
            thumbnails.setObject(image, forKey: key)
        }
        return image
    }
}

extension NotebookSession: PagedCanvasDelegate {
    func paperAppearance(of page: Page, in appearance: PaperAppearance) -> PaperAppearance {
        page.paperAppearance(in: appearance) { pdfSources[$0] }
    }

    func backgroundRenderer(for page: Page, appearance: PaperAppearance) -> any PageBackgroundRenderer {
        page.backgroundRenderer(appearance: appearance) { pdfSources[$0] }
    }

    func ink(for pageID: Page.ID) async -> [PKStroke] {
        await ink.beginDisplaying(pageID)
    }

    func canvasDidEndDisplayingInk(of pageID: Page.ID) {
        ink.endDisplaying(pageID)
    }

    func canvasDidChangeInk(_ changes: [PageInkChange]) {
        // A page can be removed while the canvas still reports what was last drawn on it.
        let changes = changes.filter { document.index(of: $0.pageID) != nil }
        take(changes)
        history.record(changes)
        refreshUndoAvailability()
    }

    func canvasDidShowPage(at index: Int) {
        currentPageIndex = index
    }
}
