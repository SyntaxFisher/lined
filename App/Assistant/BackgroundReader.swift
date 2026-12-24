import Foundation
import LinedAssistant
import LinedModel
import LinedStorage
import Observation
import PencilKit

/// Has the AI read the notebooks before anybody asks about them, a few pages at a time, and keeps what
/// it says each page is about beside the page.
///
/// It works while the app is open and starts with the notebook that changed last. What is left to do
/// follows from the files alone, so it can stop at any moment and goes on where it was.
@Observable
final class BackgroundReader {
    typealias Summarize = (AssistantExcerpt) async throws -> [AssistantPageSummary]

    /// How many pages are left to read, as far as is known.
    private(set) var pagesLeft = 0
    /// Why it has paused, if it has.
    private(set) var failure: AssistantError?

    @ObservationIgnored private let library: LibraryModel
    @ObservationIgnored private let packages: NotebookPackageStore
    @ObservationIgnored private var connection: BackendConnection?
    @ObservationIgnored private var work: Task<Void, Never>?
    /// The notebooks that were read to the end, with the date of their last change then.
    @ObservationIgnored private var finished: [Notebook.ID: Date] = [:]

    /// Somebody who has just written on a page is likely to go on.
    private static let restBeforeReading: TimeInterval = 60
    private static let timeBetweenPasses = Duration.seconds(20)

    init(library: LibraryModel, packages: NotebookPackageStore) {
        self.library = library
        self.packages = packages
    }

    /// Reads through this connection from now on, or stops when there is none.
    func use(_ connection: BackendConnection?) {
        guard connection != self.connection else { return }
        self.connection = connection
        work?.cancel()
        failure = nil
        work = connection.map { connection in
            Task { await run(AssistantClient(connection: connection).summaries) }
        }
    }

    private func run(_ summarize: Summarize) async {
        var failuresInARow = 0
        while !Task.isCancelled {
            var pause = Self.timeBetweenPasses
            do {
                try await readOutstandingPages(summarize: summarize)
                failure = nil
                failuresInARow = 0
            } catch let error as AssistantError {
                guard !Task.isCancelled else { return }
                pause = error.pauseInBackground(failuresInARow: failuresInARow)
                // Another request that is still running is no failure to speak of.
                if error != .busy { failure = error }
                failuresInARow += 1
            } catch {
                return
            }
            try? await Task.sleep(for: pause)
        }
    }

    /// Reads all pages that are new or have changed, except where somebody is writing.
    ///
    /// - Parameter date: Only ink older than this is read.
    func readOutstandingPages(inkOlderThan date: Date? = nil, summarize: Summarize) async throws {
        var left: [Notebook.ID: Int] = [:]
        var beingWritten: Set<Notebook.ID> = []
        func nextNotebook(where isIncluded: (Notebook) -> Bool = { _ in true }) -> Notebook? {
            library.library.notebooks
                .filter { finished[$0.id] != $0.modifiedAt && !beingWritten.contains($0.id) && isIncluded($0) }
                .max { $0.modifiedAt < $1.modifiedAt }
        }
        func look(into notebook: Notebook) async throws -> NotebookToRead? {
            let limit = date ?? .now.addingTimeInterval(-Self.restBeforeReading)
            let found = await NotebookToRead.open(packages.package(for: notebook.id), inkOlderThan: limit)
            try Task.checkCancellation()
            left[notebook.id] = found?.unread.ready.count
            if found?.unread.ready.isEmpty ?? true {
                if found?.unread.hasFreshInk == true { beingWritten.insert(notebook.id) } else { finished[notebook.id] = notebook.modifiedAt }
            }
            pagesLeft = left.values.reduce(0, +)
            return found
        }

        while let notebook = nextNotebook(where: { left[$0.id] == nil }) {
            _ = try await look(into: notebook)
        }
        while let notebook = nextNotebook() {
            guard let found = try await look(into: notebook), !found.unread.ready.isEmpty else { continue }
            let pageIDs = Array(found.unread.ready.prefix(AssistantExcerpt.maximumPageCount))
            let batch = await found.pictures(of: pageIDs)
            let excerpt = AssistantExcerpt(notebookTitle: notebook.title, pageCount: found.document.pages.count, pages: batch.pages.map(\.picture))
            let texts = excerpt.pages.isEmpty ? [:] : try await Self.read(excerpt, summarize: summarize)
            try Task.checkCancellation()
            let summaries = batch.pages.map { page in
                (page.id, PageSummary(text: texts[page.picture.page] ?? "", readAt: batch.takenAt, includesInk: page.hasInk))
            }
            if await !found.write(summaries) || batch.pages.count < pageIDs.count {
                // Reading the same pages again and again would cost without end.
                finished[notebook.id] = notebook.modifiedAt
                left[notebook.id] = 0
            }
        }
        pagesLeft = 0
    }

    /// - Returns: The summaries by page number. One that is missing was refused.
    private static func read(_ excerpt: AssistantExcerpt, summarize: Summarize) async throws -> [Int: String] {
        do {
            return Dictionary(try await summarize(excerpt).map { ($0.page, $0.text) }) { first, _ in first }
        } catch let error as AssistantError where error == .declined || error == .tooLong {
            guard excerpt.pages.count > 1 else { return [:] }
            // One page must not keep the others from being read.
            var summaries: [Int: String] = [:]
            for page in excerpt.singlePages {
                summaries.merge(try await read(page, summarize: summarize)) { first, _ in first }
            }
            return summaries
        }
    }
}

private extension AssistantError {
    func pauseInBackground(failuresInARow: Int) -> Duration {
        switch self {
        case .busy: .seconds(15)
        case .offline: .seconds(60)
        case .quotaExceeded, .unauthorized: .seconds(3600)
        case .declined, .tooLong, .unavailable: .seconds(min(300 << min(failuresInARow, 4), 3600))
        }
    }
}

/// A notebook as it is on disk, with the pages the AI has yet to read.
private nonisolated struct NotebookToRead: Sendable {
    struct Picture: Sendable {
        let id: Page.ID
        let picture: AssistantPage
        let hasInk: Bool
    }

    let package: NotebookPackage
    let document: NotebookDocument
    let unread: UnreadPages

    /// - Returns: `nil` when the notebook cannot be read.
    @concurrent
    static func open(_ package: NotebookPackage, inkOlderThan date: Date) async -> NotebookToRead? {
        guard let document = try? package.readDocument() else { return nil }
        return NotebookToRead(package: package, document: document, unread: package.unreadPages(of: document, inkOlderThan: date))
    }

    @concurrent
    func pictures(of pageIDs: [Page.ID]) async -> (pages: [Picture], takenAt: Date) {
        let takenAt = Date.now
        var pictures: [Picture] = []
        for (number, page) in zip(1..., document.pages) where pageIDs.contains(page.id) {
            let ink = try? package.readDrawing(for: page.id)
            let jpeg = await PagePictureForAI.jpeg(
                pageSize: page.size.cgSize,
                background: page.backgroundRenderer(appearance: .light) { try? package.openPDFSource($0) },
                drawing: ink.flatMap { try? PKDrawing(data: $0) } ?? PKDrawing()
            )
            if let jpeg {
                pictures.append(Picture(id: page.id, picture: AssistantPage(page: number, picture: jpeg), hasInk: ink != nil))
            }
        }
        return (pictures, takenAt)
    }

    /// - Returns: Whether all of them were written.
    @concurrent
    func write(_ summaries: [(Page.ID, PageSummary)]) async -> Bool {
        do {
            for (pageID, summary) in summaries { try package.writeSummary(summary, for: pageID) }
            return true
        } catch {
            return false
        }
    }
}
