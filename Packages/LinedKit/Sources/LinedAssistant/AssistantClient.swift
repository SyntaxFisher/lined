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
    /// The backend or the model behind it does not work at the moment.
    case unavailable
    case offline
}

/// Talks to the Lined backend, which asks the AI.
public struct AssistantClient: Sendable {
    public enum Event: Equatable, Sendable {
        /// The next piece of the explanation.
        case text(String)
        /// The end of the explanation, which is cut short if the model ran out of room.
        case finished(Quota, isTruncated: Bool)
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

    /// Explains a circled passage. The events end with `finished` or an `AssistantError`.
    ///
    /// - Parameters:
    ///   - region: What was circled, as a JPEG.
    ///   - page: The page it is on, as a JPEG.
    public func explain(region: Data, page: Data) -> AsyncThrowingStream<Event, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Self.translatingErrors {
                        try await stream(region: region, page: page) { continuation.yield($0) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func stream(region: Data, page: Data, onEvent: (Event) -> Void) async throws {
        var request = connection.request("v1/explanations")
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.httpBody = try JSONEncoder().encode(["region": region.base64EncodedString(), "page": page.base64EncodedString()])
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
            case "done":
                let end = try Self.decoder.decode(DoneEvent.self, from: data)
                onEvent(.finished(end.quota, isTruncated: end.truncated))
                return
            case "error":
                throw Self.error(status: 200, body: data)
            default:
                continue
            }
        }
        // The connection ended before the explanation did.
        throw AssistantError.unavailable
    }

    private struct AccountResponse: Decodable { let quota: Quota }
    private struct TextEvent: Decodable { let text: String }
    private struct DoneEvent: Decodable { let quota: Quota; let truncated: Bool }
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
