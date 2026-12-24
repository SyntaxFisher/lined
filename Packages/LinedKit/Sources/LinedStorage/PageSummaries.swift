import Foundation
import LinedModel

/// The pages of a notebook the AI has not read yet, or not since they changed.
public struct UnreadPages: Equatable, Sendable {
    /// Pages that can be read now, in the order of the notebook.
    public var ready: [Page.ID] = []
    /// Whether there are pages somebody has just written on, which are better read later.
    public var hasFreshInk = false

    public init() {}
}

extension NotebookPackage {
    /// - Parameter date: Pages with ink newer than this are not ready yet.
    public func unreadPages(of document: NotebookDocument, inkOlderThan date: Date) -> UnreadPages {
        var unread = UnreadPages()
        for page in document.pages {
            let inkChangedAt = drawingModificationDate(for: page.id)
            if inkChangedAt == nil, page.isPaper { continue }
            if let summary = readSummary(for: page.id), summary.isCurrent(inkChangedAt: inkChangedAt) { continue }
            if let inkChangedAt, inkChangedAt > date {
                unread.hasFreshInk = true
            } else {
                unread.ready.append(page.id)
            }
        }
        return unread
    }

    /// What is known about the pages. A summary can be older than the last changes to its page.
    public func summaries(of document: NotebookDocument) -> [Page.ID: String] {
        var summaries: [Page.ID: String] = [:]
        for page in document.pages {
            guard let text = readSummary(for: page.id)?.text, !text.isEmpty else { continue }
            if page.isPaper, drawingModificationDate(for: page.id) == nil { continue }
            summaries[page.id] = text
        }
        return summaries
    }
}

private extension Page {
    var isPaper: Bool {
        if case .paper = background { true } else { false }
    }
}
