import Foundation
import LinedAssistant
import Testing
@testable import Lined

@MainActor
struct AssistantChatTests {
    private typealias Event = AssistantClient.Event

    private let chat = AssistantChat()

    private func finished(calls: String = "[]") throws -> Event {
        let json = #"{"quota":{"remaining":0.5,"resetsAt":"2027-01-01T00:00:00Z"},"truncated":false,"content":"[]","calls":\#(calls)}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return .finished(try decoder.decode(AssistantAnswer.self, from: Data(json.utf8)))
    }

    /// Runs the chat with one list of events per step and returns what the AI asked to look up.
    @discardableResult
    private func run(_ steps: [[Event]], endingWith failure: AssistantError? = nil) async -> [AssistantCall.Request] {
        var steps = steps
        var requests: [AssistantCall.Request] = []
        await chat.run { _ in
            let events = steps.removeFirst()
            let isLast = steps.isEmpty
            return AsyncThrowingStream { continuation in
                events.forEach { continuation.yield($0) }
                continuation.finish(throwing: isLast ? failure : nil)
            }
        } start: {
            AssistantConversation(notebookTitle: "Analysis", pageCount: 9, summaries: [], region: Data(), page: AssistantPage(page: 7, picture: Data()))
        } lookUp: { call in
            requests.append(call.request)
            return AssistantCallResult(call: call)
        }
        return requests
    }

    @Test func looksUpWhatTheAIAsksForAndGoesOn() async throws {
        let calls = #"[{"id":"a","name":"view_pages","input":{"pages":[3]}},{"id":"b","name":"search_notebook","input":{"query":"NPV"}}]"#
        let requests = await run([
            [try finished(calls: calls)],
            [.calculating, .calculating, .text("\n\nThe "), .text("answer."), try finished()],
        ])
        #expect(requests == [.viewPages([3]), .search("NPV")])
        #expect(chat.items.map(\.content) == [
            .activity(.viewing([3])), .activity(.searching("NPV")), .activity(.calculating), .text("The answer."),
        ])
        #expect(chat.phase == .finished(isTruncated: false))
    }

    @Test func takesFurtherQuestions() async throws {
        await run([[.text("First."), try finished()]])
        chat.ask("Why?")
        #expect(chat.phase == .working && !chat.canAsk)
        await run([[.text("Because."), try finished()]])
        #expect(chat.items.map(\.content) == [.text("First."), .question("Why?"), .text("Because.")])
        #expect(chat.canAsk)
    }

    @Test func aRetryRepeatsOnlyTheStepThatFailed() async throws {
        let calls = #"[{"id":"a","name":"view_pages","input":{"pages":[3]}}]"#
        await run([[try finished(calls: calls)], [.text("Half")]], endingWith: .offline)
        #expect(chat.phase == .failed(.offline))
        chat.prepareRetry()
        await run([[.text("Whole."), try finished()]])
        #expect(chat.items.map(\.content) == [.activity(.viewing([3])), .text("Whole.")])
    }

    @Test func anAIThatNeverStopsLookingThingsUpIsStopped() async throws {
        let step = [try finished(calls: #"[{"id":"a","name":"dance","input":{}}]"#)]
        await run(Array(repeating: step, count: 20))
        #expect(chat.phase == .failed(.unavailable))
    }
}
