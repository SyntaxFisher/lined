import Foundation
import LinedModel
import Observation
import PencilKit

/// Pages that were copied, for pasting them into the same or another notebook. They are kept as they
/// were when they were copied, until others are copied or the app is closed.
struct CopiedPages {
    struct Item {
        let size: PageSize
        let background: PageBackground
        let drawing: PKDrawing
    }

    let items: [Item]
    /// Copies of the PDFs that the pages show, which outlive the notebook they come from.
    let pdfSources: [PDFSource.ID: URL]
}

/// The copied pages, for all notebooks of the app.
@Observable
final class PageClipboard {
    var pages: CopiedPages? {
        didSet { revision += 1 }
    }

    /// Counts how often pages were copied.
    private(set) var revision = 0
}
