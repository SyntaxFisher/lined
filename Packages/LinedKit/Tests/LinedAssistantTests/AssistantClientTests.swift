import Foundation
import Synchronization
import Testing
@testable import LinedAssistant

/// Answers the requests of a session as each test's backend would.
private final class StubProtocol: URLProtocol {
    struct Answer: Sendable {
        var status = 200
        var body = ""
        var failure: URLError.Code?
    }

    /// Answers by host, so that tests can run at the same time.
    static let answers = Mutex<[String: Answer]>([:])
    static let requests = Mutex<[String: URLRequest]>([:])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let host = url.host(), let answer = Self.answers.withLock({ $0[host] }) else { return }
        Self.requests.withLock { $0[host] = request }
        if let failure = answer.failure {
            client?.urlProtocol(self, didFailWithError: URLError(failure))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

struct AssistantClientTests {
    private let host = "\(UUID().uuidString.lowercased()).example.com"

    private func client(_ answer: StubProtocol.Answer) throws -> AssistantClient {
        StubProtocol.answers.withLock { $0[host] = answer }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let connection = try #require(BackendConnection(accessLink: "https://\(host)/#token"))
        return AssistantClient(connection: connection, session: URLSession(configuration: configuration))
    }

    private func events(_ answer: StubProtocol.Answer) async throws -> [AssistantClient.Event] {
        var events: [AssistantClient.Event] = []
        for try await event in try client(answer).answer(to: conversation) { events.append(event) }
        return events
    }

    private let conversation = AssistantConversation(
        notebookTitle: "Analysis", pageCount: 9, summaries: [], region: Data([1]), page: AssistantPage(page: 7, picture: Data([2]))
    )
    private let quota = #"{"remaining":0.75,"resetsAt":"2027-01-01T00:00:00Z"}"#

    @Test func readsAnAnswer() async throws {
        let stream = """
        event: text
        data: {"text":"The power\\n"}

        : waiting

        event: text
        data: {"text":"rule: x²"}

        event: calculating
        data: {}

        event: picture
        data: {"data":"AQI="}

        event: done
        data: {"quota":\(quota),"truncated":false,"content":"[]","container":"c1","calls":[{"id":"a","name":"view_pages","input":{"pages":[3,4]}},{"id":"b","name":"search_notebook","input":{"query":"NPV"}},{"id":"c","name":"view_pages","input":{"pages":"3"}},{"id":"d","name":"dance","input":null}]}


        """
        let expected = Quota(remaining: 0.75, resetsAt: Date(timeIntervalSince1970: 1_798_761_600))
        let calls = [
            AssistantCall(id: "a", request: .viewPages([3, 4])), AssistantCall(id: "b", request: .search("NPV")),
            AssistantCall(id: "c", request: .unknown), AssistantCall(id: "d", request: .unknown),
        ]
        let answer = AssistantAnswer(quota: expected, truncated: false, calls: calls, content: "[]", container: "c1")
        #expect(try await events(.init(body: stream)) == [
            .text("The power\n"), .text("rule: x²"), .calculating, .picture(Data([1, 2])), .finished(answer),
        ])
        let request = StubProtocol.requests.withLock { $0[host] }
        #expect(request?.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        #expect(request?.url?.absoluteString == "https://\(host)/v1/answers")
    }

    @Test func readsTheQuota() async throws {
        #expect(try await client(.init(body: #"{"quota":\#(quota)}"#)).quota().remaining == 0.75)
    }

    @Test func readsSummariesButNotOverNetworksToBeSpared() async throws {
        let body = #"{"quota":\#(quota),"summaries":[{"page":3,"text":"Limits"},{"page":4,"text":""}]}"#
        let excerpt = AssistantExcerpt(notebookTitle: "Analysis", pageCount: 9, pages: [AssistantPage(page: 3, picture: Data([1]))])
        let summaries = try await client(.init(body: body)).summaries(of: excerpt)
        #expect(summaries == [AssistantPageSummary(page: 3, text: "Limits"), AssistantPageSummary(page: 4, text: "")])
        let request = StubProtocol.requests.withLock { $0[host] }
        #expect(request?.url?.path() == "/v1/summaries" && request?.allowsConstrainedNetworkAccess == false)
        await #expect(throws: AssistantError.declined) {
            try await client(.init(status: 422, body: #"{"error":"declined"}"#)).summaries(of: excerpt)
        }
    }

    @Test(arguments: [
        (401, "unauthorized", AssistantError.unauthorized), (402, "quota_exceeded", .quotaExceeded), (429, "busy", .busy),
        (503, "server_budget_exceeded", .unavailable), (200, "declined", .declined), (413, "too_long", .tooLong), (200, "model_unavailable", .unavailable),
    ])
    func tellsFailuresApart(status: Int, code: String, expected: AssistantError) async throws {
        let body = #"{"error":"\#(code)"}"#
        await #expect(throws: expected) {
            try await events(.init(status: status, body: status == 200 ? "event: error\ndata: \(body)\n\n" : body))
        }
    }

    @Test func anAnswerThatBreaksOffIsAFailure() async throws {
        await #expect(throws: AssistantError.unavailable) {
            try await events(.init(body: "event: text\ndata: {\"text\":\"half\"}\n\n"))
        }
    }

    @Test func tellsBeingOfflineFromABackendThatIsDown() async throws {
        await #expect(throws: AssistantError.offline) { try await events(.init(failure: .notConnectedToInternet)) }
        await #expect(throws: AssistantError.unavailable) { try await events(.init(failure: .cannotConnectToHost)) }
        await #expect(throws: AssistantError.unavailable) { try await events(.init(status: 502, body: "<html>")) }
    }
}

struct BackendConnectionTests {
    @Test func anAccessLinkSurvivesBeingStored() throws {
        let connection = try #require(BackendConnection(accessLink: "  https://lined.example.com/#ab-C_1\n"))
        #expect(connection.baseURL.absoluteString == "https://lined.example.com/")
        #expect(BackendConnection(accessLink: connection.accessLink) == connection)
    }

    @Test func aBackendUnderAPathKeepsIt() throws {
        let connection = try #require(BackendConnection(accessLink: "https://example.com/lined/#t"))
        #expect(connection.request("v1/account").url?.absoluteString == "https://example.com/lined/v1/account")
    }

    @Test(arguments: ["", "hello", "https://lined.example.com/", "https://lined.example.com/#", "http://lined.example.com/#t", "https:///#t", "https://a.com/#a%0Ab"])
    func otherTextIsNoAccessLink(text: String) {
        #expect(BackendConnection(accessLink: text) == nil)
    }

    @Test func onlyTheSameMachineGoesWithoutEncryption() {
        #expect(BackendConnection(accessLink: "http://127.0.0.1:8787/#t") != nil)
        #expect(BackendConnection(accessLink: "http://127.0.0.1.example.com/#t") == nil)
    }
}
