import Foundation

/// A page of a notebook as a JPEG. Pages count from 1.
public struct AssistantPage: Encodable, Equatable, Sendable {
    public let page: Int
    public let picture: Data

    public init(page: Int, picture: Data) {
        self.page = page
        self.picture = picture
    }
}

/// Something the AI wants from the open notebook before it goes on.
public struct AssistantCall: Decodable, Equatable, Sendable {
    public enum Request: Equatable, Sendable {
        case viewPages([Int])
        case search(String)
        /// A call this version of the app does not know, or one that makes no sense.
        case unknown
    }

    public let id: String
    public let request: Request

    public init(id: String, request: Request) {
        self.id = id
        self.request = request
    }

    private enum CodingKeys: CodingKey { case id, name, input }
    private struct Input: Decodable {
        let pages: [Int]?
        let query: String?
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        let input = try? container.decode(Input.self, forKey: .input)
        request = switch try container.decode(String.self, forKey: .name) {
        case "view_pages": input?.pages.map(Request.viewPages) ?? .unknown
        case "search_notebook": input?.query.map(Request.search) ?? .unknown
        default: .unknown
        }
    }
}

/// What the app found for a call.
public struct AssistantCallResult: Encodable, Equatable, Sendable {
    let call: String
    let text: String
    let pages: [AssistantPage]

    public init(call: AssistantCall, text: String = "", pages: [AssistantPage] = []) {
        self.call = call.id
        self.text = text
        self.pages = pages
    }
}

/// The end of an answer.
public struct AssistantAnswer: Decodable, Equatable, Sendable {
    public let quota: Quota
    /// Whether the AI ran out of room.
    public let truncated: Bool
    /// What the AI wants to know before it goes on. The answer is complete when there is nothing.
    public let calls: [AssistantCall]
    /// The answer in a form that only the backend reads.
    let content: String
    let container: String?
}

/// What was said about a circled passage so far. The backend remembers nothing, so all of it is sent
/// along with each question.
public struct AssistantConversation: Encodable, Equatable, Sendable {
    enum Entry: Equatable, Sendable {
        case passage(region: Data, AssistantPage)
        case question(String)
        case answer(content: String, isComplete: Bool)
        case results([AssistantCallResult])
    }

    struct Notebook: Encodable, Equatable, Sendable {
        let title: String
        let pageCount: Int
        let summaries: [AssistantPageSummary]
    }

    let notebook: Notebook
    private(set) var container: String?
    private(set) var entries: [Entry]

    /// - Parameters:
    ///   - summaries: What is known about the pages of the notebook.
    ///   - region: What was circled, as a JPEG.
    ///   - page: The page it is on.
    public init(notebookTitle: String, pageCount: Int, summaries: [AssistantPageSummary], region: Data, page: AssistantPage) {
        notebook = Notebook(title: notebookTitle, pageCount: pageCount, summaries: summaries)
        entries = [.passage(region: region, page)]
    }

    public mutating func append(_ answer: AssistantAnswer) {
        container = answer.container ?? container
        entries.append(.answer(content: answer.content, isComplete: answer.calls.isEmpty))
    }

    public mutating func append(_ results: [AssistantCallResult]) {
        entries.append(.results(results))
    }

    /// Asks a further question. What followed the last complete answer, such as a question the AI
    /// declined, is forgotten.
    public mutating func ask(_ question: String) {
        let isSettled = { (entry: Entry) in
            switch entry {
            case .passage, .answer(_, isComplete: true): true
            case .question, .results, .answer: false
            }
        }
        entries.removeSubrange((entries.lastIndex(where: isSettled) ?? 0) + 1 ..< entries.endIndex)
        entries.append(.question(question))
    }
}

extension AssistantConversation.Entry: Encodable {
    private enum CodingKeys: CodingKey { case kind, region, page, picture, text, content, results }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .passage(let region, let page):
            try container.encode("passage", forKey: .kind)
            try container.encode(region, forKey: .region)
            try container.encode(page.page, forKey: .page)
            try container.encode(page.picture, forKey: .picture)
        case .question(let text):
            try container.encode("question", forKey: .kind)
            try container.encode(text, forKey: .text)
        case .answer(let content, _):
            try container.encode("answer", forKey: .kind)
            try container.encode(content, forKey: .content)
        case .results(let results):
            try container.encode("results", forKey: .kind)
            try container.encode(results, forKey: .results)
        }
    }
}
