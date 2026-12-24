import Foundation
import LinedAssistant
import LinedModel
import LinedStorage
import PencilKit
import Testing
@testable import Lined

@MainActor
final class BackgroundReaderTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let packages: NotebookPackageStore
    private let library: LibraryModel
    private let reader: BackgroundReader
    /// The page numbers of each request, with the title of the notebook.
    private var requests: [String] = []

    init() throws {
        let location = StorageLocation(root: directory)
        try FileManager.default.createDirectory(at: location.notebooks, withIntermediateDirectories: true)
        packages = NotebookPackageStore(directory: location.notebooks)
        library = LibraryModel(library: Library(), index: LibraryIndexStore(fileURL: location.libraryIndex), packages: packages)
        reader = BackgroundReader(library: library, packages: packages)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// A notebook of paper with ink on all pages but the last.
    private func addNotebook(_ title: String, inkedPages: Int) async throws -> (id: Notebook.ID, package: NotebookPackage, pages: [Page]) {
        let notebook = try await library.createNotebook(titled: title, template: .lined, pageSize: .a4(.portrait), in: nil)
        let package = packages.package(for: notebook.id)
        var document = try package.readDocument()
        for _ in 0..<inkedPages { document.insert(document.pages[0].successor(), at: 0) }
        try package.writeDocument(document)
        for page in document.pages.dropLast() { try write(on: page, in: package) }
        return (notebook.id, package, document.pages)
    }

    private func write(on page: Page, in package: NotebookPackage) throws {
        let line = PKStroke.line(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 300, y: 140), width: 4)
        try package.writeDrawing(PKDrawing(strokes: [line]).dataRepresentation(), for: page.id)
    }

    /// Reads what is outstanding, also ink that was written just now, with an AI that refuses the given pages.
    private func read(inkOlderThan date: Date = .distantFuture, refusing refused: Set<Int> = []) async throws {
        requests = []
        try await reader.readOutstandingPages(inkOlderThan: date) { excerpt in
            let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(excerpt)) as? [String: Any]
            let title = (sent?["notebook"] as? [String: Any])?["title"] as? String ?? ""
            requests.append("\(title) \(PageRanges.description(of: excerpt.pages.map(\.page)))")
            if excerpt.pages.contains(where: { refused.contains($0.page) }) { throw AssistantError.declined }
            return excerpt.pages.map { AssistantPageSummary(page: $0.page, text: "\(title) \($0.page)") }
        }
    }

    @Test func readsAllPagesInBatchesStartingWithTheLatestNotebook() async throws {
        let old = try await addNotebook("Old", inkedPages: 2)
        let new = try await addNotebook("New", inkedPages: 10)
        try await read()
        #expect(requests == ["New 1-8", "New 9-10", "Old 1-2"])
        #expect(reader.pagesLeft == 0)
        #expect(new.package.readSummary(for: new.pages[9].id)?.text == "New 10")
        #expect(new.package.readSummary(for: new.pages[10].id) == nil)

        try await read()
        #expect(requests.isEmpty)

        try write(on: old.pages[1], in: old.package)
        library.markNotebookModified(old.id)
        try await read()
        #expect(requests == ["Old 2"])
    }

    @Test func leavesPagesAloneThatSomebodyIsWritingOn() async throws {
        _ = try await addNotebook("New", inkedPages: 2)
        try await read(inkOlderThan: .now.addingTimeInterval(-60))
        #expect(requests.isEmpty)
        try await read()
        #expect(requests == ["New 1-2"])
    }

    @Test func aRefusedPageIsNotAskedForAgainAndKeepsNoOtherFromBeingRead() async throws {
        let notebook = try await addNotebook("New", inkedPages: 3)
        try await read(refusing: [2])
        #expect(requests == ["New 1-3", "New 1", "New 2", "New 3"])
        #expect(notebook.package.summaries(of: try notebook.package.readDocument()).count == 2)
        library.markNotebookModified(notebook.id)
        try await read()
        #expect(requests.isEmpty)
    }

    @Test func goesOnWhereItWasAfterAFailure() async throws {
        _ = try await addNotebook("New", inkedPages: 10)
        var count = 0
        await #expect(throws: AssistantError.offline) {
            try await reader.readOutstandingPages(inkOlderThan: .distantFuture) { excerpt in
                count += 1
                if count == 2 { throw AssistantError.offline }
                return []
            }
        }
        #expect(reader.pagesLeft == 2)
        try await read()
        #expect(requests == ["New 9-10"])
    }

    @Test func aNotebookDeletedMeanwhileStaysDeleted() async throws {
        let notebook = try await addNotebook("New", inkedPages: 10)
        var count = 0
        try await reader.readOutstandingPages(inkOlderThan: .distantFuture) { [library] _ in
            count += 1
            library.perform { try library.delete([.notebook(notebook.id)]) }
            return []
        }
        #expect(count == 1)
        #expect(try packages.storedNotebookIDs().isEmpty)
    }

    @Test func theAIKnowsAndFindsWhatItReadBefore() async throws {
        let notebook = try await addNotebook("Limits", inkedPages: 2)
        try await read()
        let session = try await NotebookSession.open(notebook.id, in: packages) {}
        let passage = CircledPassage(pageID: notebook.pages[1].id, region: CGRect(x: 90, y: 90, width: 220, height: 60), place: .zero)
        let conversation = try #require(await session.conversation(about: passage, notebookTitle: "Limits"))
        let sent = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(conversation)) as? [String: Any])
        let summaries = (sent["notebook"] as? [String: Any])?["summaries"] as? [[String: Any]]
        #expect(summaries?.map { $0["page"] as? Int } == [1, 2])
        #expect(await session.lookUp(AssistantCall(id: "a", request: .search("2 limits"))) == AssistantCallResult(
            call: AssistantCall(id: "a", request: .unknown), text: """
            Page 2, from its summary: Limits 2
            Handwritten pages without a summary, which are not searched: 3.
            """
        ))
    }

    @Test func worksInTheBackgroundOnlyWhenAllowed() throws {
        let name = "test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let keychain = Keychain(account: name)
        defer { keychain.write(nil) }
        keychain.write("https://lined.example.com/#token")

        let assistant = AssistantModel(keychain: keychain, defaults: defaults)
        assistant.isWanted = true
        #expect(!assistant.worksInBackground && assistant.backgroundConnection == nil)
        assistant.worksInBackground = true
        #expect(assistant.backgroundConnection != nil)
        #expect(AssistantModel(keychain: keychain, defaults: defaults).worksInBackground)
        assistant.isWanted = false
        #expect(assistant.backgroundConnection == nil)
    }
}
