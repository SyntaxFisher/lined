import Foundation

/// What is left of the account's month.
public struct Quota: Decodable, Equatable, Sendable {
    /// From 0 to 1.
    public let remaining: Double
    public let resetsAt: Date
}

public enum AssistantError: Error, Equatable {
    /// The access link does not work, or no longer.
    case unauthorized
    case quotaExceeded
    /// Too many requests at the same time.
    case busy
    /// The model does not answer what was asked.
    case declined
    /// The conversation has too many pages or questions to go on.
    case tooLong
    /// The backend or the model behind it does not work at the moment.
    case unavailable
    case offline
}

/// Talks to the Lined backend, which asks the AI.
public struct AssistantClient: Sendable {
    public enum Event: Equatable, Sendable {
        /// The next piece of the answer.
        case text(String)
        /// The AI has begun to calculate or to draw.
        case calculating
        /// A picture the AI has drawn.
        case picture(Data)
        case finished(AssistantAnswer)
    }

    private let connection: BackendConnection
    private let session: URLSession

    public init(connection: BackendConnection, session: URLSession = .shared) {
        self.connection = connection
        self.session = session
    }

    public func quota() async throws -> Quota {
        try await Self.translatingErrors {
            let (data, response) = try await session.data(for: connection.request("v1/account"))
            guard Self.status(of: response) == 200 else { throw Self.error(status: Self.status(of: response), body: data) }
            return try Self.decoder.decode(AccountResponse.self, from: data).quota
        }
    }

    /// Says what each page is about, for later answers. Nobody waits for it, so it leaves networks alone
    /// that are to be used sparingly, and the backend puts answers first.
    public func summaries(of excerpt: AssistantExcerpt) async throws -> [AssistantPageSummary] {
        try await Self.translatingErrors {
            var request = connection.request("v1/summaries")
            request.httpMethod = "POST"
            request.timeoutInterval = 120
            request.allowsConstrainedNetworkAccess = false
            request.httpBody = try JSONEncoder().encode(excerpt)
            let (data, response) = try await session.data(for: request)
            guard Self.status(of: response) == 200 else { throw Self.error(status: Self.status(of: response), body: data) }
            return try Self.decoder.decode(SummariesResponse.self, from: data).summaries
        }
    }

    /// Asks for the next answer. The events end with `finished` or an `AssistantError`.
    public func answer(to conversation: AssistantConversation) -> AsyncThrowingStream<Event, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Self.translatingErrors {
                        try await stream(conversation) { continuation.yield($0) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func stream(_ conversation: AssistantConversation, onEvent: (Event) -> Void) async throws {
        var request = connection.request("v1/answers")
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.httpBody = try JSONEncoder().encode(conversation)
        let (bytes, response) = try await session.bytes(for: request)
        guard Self.status(of: response) == 200 else {
            var body = Data()
            for try await byte in bytes.prefix(4096) { body.append(byte) }
            throw Self.error(status: Self.status(of: response), body: body)
        }
        var parser = ServerSentEventParser()
        for try await line in bytes.lines {
            guard let event = parser.take(line) else { continue }
            let data = Data(event.data.utf8)
            switch event.name {
            case "text":
                onEvent(.text(try Self.decoder.decode(TextEvent.self, from: data).text))
            case "calculating":
                onEvent(.calculating)
            case "picture":
                onEvent(.picture(try Self.decoder.decode(PictureEvent.self, from: data).data))
            case "done":
                onEvent(.finished(try Self.decoder.decode(AssistantAnswer.self, from: data)))
                return
            case "error":
                throw Self.error(status: 200, body: data)
            default:
                continue
            }
        }
        // The connection ended before the answer did.
        throw AssistantError.unavailable
    }

    private struct AccountResponse: Decodable { let quota: Quota }
    private struct SummariesResponse: Decodable { let summaries: [AssistantPageSummary] }
    private struct TextEvent: Decodable { let text: String }
    private struct PictureEvent: Decodable { let data: Data }
    private struct ErrorResponse: Decodable { let error: String }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private static func status(of response: URLResponse) -> Int {
        (response as? HTTPURLResponse)?.statusCode ?? 0
    }

    private static func error(status: Int, body: Data) -> AssistantError {
        switch (try? decoder.decode(ErrorResponse.self, from: body))?.error {
        case "unauthorized": .unauthorized
        case "quota_exceeded": .quotaExceeded
        case "busy": .busy
        case "declined": .declined
        case "too_long": .tooLong
        default: .unavailable
        }
    }

    private static func translatingErrors<Value>(_ work: () async throws -> Value) async throws -> Value {
        do {
            return try await work()
        } catch let error as AssistantError {
            throw error
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: throw AssistantError.offline
            default: throw AssistantError.unavailable
            }
        } catch is DecodingError {
            throw AssistantError.unavailable
        }
    }
}
