import Foundation
import LinedModel
import PencilKit
import UIKit

/// A report of what happened in a notebook in the last minute, for the tester of a build to share:
/// a zip archive with
///
/// - `report.json`: the app, the device, the notebook's pages and what the canvas shows,
/// - `events.jsonl`: the strokes and everything else that happened, one event per line,
/// - `pages/`: the ink of the pages in view as PencilKit data in page points, and as a picture.
@MainActor
enum DiagnosticsReport {
    private struct Summary: Encodable {
        struct App: Encodable {
            let version: String
            let build: String
        }

        struct Device: Encodable {
            let model: String
            let system: String
        }

        struct NotebookSummary: Encodable {
            let title: String
            let currentPage: Int
            let pages: [Page]
        }

        let exportedAt: Date
        let window: TimeInterval
        let app: App
        let device: Device
        let notebook: NotebookSummary
        let canvas: CanvasSnapshot?
        /// The pages under `pages/`, by number from 1.
        let pagesInView: [Int]
    }

    /// Writes the report to a temporary zip archive.
    static func archive(of session: NotebookSession, titled title: String, log: DiagnosticsLog) async throws -> URL {
        let fileManager = FileManager.default
        let exportedAt = Date()
        let canvas = session.canvasSnapshotForDiagnostics()
        let events = log.lines()

        let folder = fileManager.temporaryDirectory.appending(path: "Diagnostics", directoryHint: .isDirectory)
        try? fileManager.removeItem(at: folder)
        let name = "Lined Diagnostics \(exportedAt.formatted(.iso8601.dateSeparator(.dash).timeSeparator(.omitted).timeZoneSeparator(.omitted)))"
        let contents = folder.appending(path: name, directoryHint: .isDirectory)
        let pagesFolder = contents.appending(path: "pages", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: pagesFolder, withIntermediateDirectories: true)

        let inView = pageIndicesInView(canvas, pageCount: session.pages.count, current: session.currentPageIndex)
        for index in inView {
            let page = session.pages[index]
            let drawing = await session.drawing(of: page.id)
            try drawing.dataRepresentation().write(to: pagesFolder.appending(path: "page-\(index + 1).drawing"))
            let picture = await PageThumbnailRenderer.image(
                pageSize: page.size.cgSize,
                background: session.backgroundRenderer(for: page, appearance: .light),
                drawing: drawing,
                maxPixelLength: 2048
            )
            if let picture, let png = UIImage(cgImage: picture).pngData() {
                try png.write(to: pagesFolder.appending(path: "page-\(index + 1).png"))
            }
        }

        let summary = Summary(
            exportedAt: exportedAt,
            window: DiagnosticsLog.window,
            app: Summary.App(
                version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
            ),
            device: Summary.Device(model: modelIdentifier, system: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"),
            notebook: Summary.NotebookSummary(title: title, currentPage: session.currentPageIndex + 1, pages: session.pages),
            canvas: canvas,
            pagesInView: inView.map { $0 + 1 }
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(summary).write(to: contents.appending(path: "report.json"))
        try events.write(to: contents.appending(path: "events.jsonl"))

        let archive = folder.appending(path: "\(name).zip")
        try zip(contents, to: archive)
        return archive
    }

    private static func pageIndicesInView(_ canvas: CanvasSnapshot?, pageCount: Int, current: Int) -> [Int] {
        guard let canvas, canvas.visibleRect.count == 4 else { return [current] }
        let visible = CGRect(rounded: canvas.visibleRect)
        let indices = canvas.pageFrames.indices.filter { CGRect(rounded: canvas.pageFrames[$0]).intersects(visible) }
        return indices.isEmpty ? [min(current, pageCount - 1)] : indices
    }

    /// The model of the device, like "iPad16,6".
    private static var modelIdentifier: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return "\(simulated) (Simulator)"
        }
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: system.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    /// Packs a folder into a zip archive, the way the system packs a folder that is shared.
    private static func zip(_ folder: URL, to archive: URL) throws {
        var coordinationError: NSError?
        var copyError: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinationError) { zipped in
            do {
                try FileManager.default.copyItem(at: zipped, to: archive)
            } catch {
                copyError = error
            }
        }
        if let error = coordinationError ?? copyError {
            throw error
        }
    }
}

private extension CGRect {
    init(rounded values: [Rounded]) {
        self.init(x: values[0].value, y: values[1].value, width: values[2].value, height: values[3].value)
    }
}
