import Foundation
import LinedModel
import LinedStorage
import Observation

/// The app's long-lived services, created once at launch.
@Observable
final class AppEnvironment {
    let library: LibraryModel
    let covers: CoverStore
    let pageClipboard = PageClipboard()
    let assistant = AssistantModel()
    let backgroundReader: BackgroundReader
    private let packages: NotebookPackageStore

    convenience init() throws {
        TemporaryFolder.removeAll()
        let caches = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        try self.init(
            location: .applicationSupport(),
            coverDirectory: caches.appending(path: "Covers", directoryHint: .isDirectory)
        )
    }

    init(location: StorageLocation, coverDirectory: URL) throws {
        let index = LibraryIndexStore(fileURL: location.libraryIndex)
        packages = NotebookPackageStore(directory: location.notebooks)
        covers = CoverStore(directory: coverDirectory, packages: packages)
        library = LibraryModel(
            library: try Self.loadLibrary(from: index, packages: packages),
            index: index,
            packages: packages
        )
        backgroundReader = BackgroundReader(library: library, packages: packages)
        let notebooks = Set(library.library.notebooks.map(\.id))
        Task { [covers] in await covers.removeCovers(keeping: notebooks) }
    }

    func openNotebook(_ id: Notebook.ID) async throws -> NotebookSession {
        try await NotebookSession.open(id, in: packages) { [library] in
            library.markNotebookModified(id)
        }
    }

    /// Writes a notebook that is not open to a temporary PDF.
    func exportPDF(of notebook: Notebook) async throws -> URL {
        let files = NotebookFiles(package: packages.package(for: notebook.id))
        let document = try await files.readDocument()
        return try await PDFExport.write(
            document.pages, titled: notebook.title, pdfSources: await files.openPDFSources(of: document)
        ) { pageID in
            await files.loadDrawing(for: pageID)
        }
    }

    /// Loads the catalog and aligns it with the notebooks on disk. An unreadable catalog is set aside
    /// and rebuilt from the notebook packages, which keeps the notebooks at the cost of their folders.
    private static func loadLibrary(from index: LibraryIndexStore, packages: NotebookPackageStore) throws -> Library {
        var library: Library
        do {
            library = try index.load()
        } catch StorageError.corruptFile {
            try index.quarantine()
            library = Library()
        }
        let recoveredTitle = String(localized: "Recovered Notebook")
        if library.reconcile(storedNotebooks: try packages.storedNotebookIDs(), recoveredTitle: recoveredTitle) {
            try index.save(library)
        }
        return library
    }
}
