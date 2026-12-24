import Foundation

/// What a page of a notebook is about. Pages count from 1.
public struct AssistantPageSummary: Codable, Equatable, Sendable {
    public let page: Int
    public let text: String

    public init(page: Int, text: String) {
        self.page = page
        self.text = text
    }
}

/// A few pages of a notebook for the AI to summarize.
public struct AssistantExcerpt: Encodable, Equatable, Sendable {
    /// How many pages the backend takes at once.
    public static let maximumPageCount = 8

    struct Notebook: Encodable, Equatable, Sendable {
        let title: String
        let pageCount: Int
    }

    let notebook: Notebook
    public let pages: [AssistantPage]

    public init(notebookTitle: String, pageCount: Int, pages: [AssistantPage]) {
        notebook = Notebook(title: notebookTitle, pageCount: pageCount)
        self.pages = pages
    }

    /// The same pages, each on its own.
    public var singlePages: [AssistantExcerpt] {
        pages.map { AssistantExcerpt(notebookTitle: notebook.title, pageCount: notebook.pageCount, pages: [$0]) }
    }
}
