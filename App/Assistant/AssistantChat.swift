import LinedAssistant
import Observation
import UIKit

/// The conversation about one circled passage: what the card shows, and the exchange behind it.
///
/// The AI answers in steps. It can ask for something from the notebook, which `lookUp` finds, and
/// goes on once it has it.
@Observable
final class AssistantChat {
    enum Activity: Equatable {
        case viewing([Int])
        case searching(String)
        case calculating
    }

    struct Item: Identifiable, Equatable {
        enum Content: Equatable {
            case question(String)
            case text(String)
            case activity(Activity)
            case picture(UIImage)
        }

        let id: Int
        var content: Content
    }

    enum Phase: Equatable {
        case working
        case finished(isTruncated: Bool)
        case failed(AssistantError)
    }

    private(set) var phase = Phase.working
    private(set) var items: [Item] = []
    /// What was left of the month after the last answer.
    private(set) var quota: Quota?

    @ObservationIgnored private var conversation: AssistantConversation?
    @ObservationIgnored private var nextID = 0
    /// How many items there were before the step in progress, which a retry repeats.
    @ObservationIgnored private var itemsBeforeStep = 0

    /// Enough to look something up, follow it further and calculate with it.
    private static let maximumSteps = 12

    var canAsk: Bool { phase != .working && conversation != nil }

    func ask(_ question: String) {
        guard canAsk else { return }
        conversation?.ask(question)
        add(.question(question))
        itemsBeforeStep = items.count
        phase = .working
    }

    func prepareRetry() {
        items.removeSubrange(itemsBeforeStep...)
        phase = .working
    }

    /// Asks for the answer that is due and follows it to its end. Cancelling the task ends it.
    ///
    /// - Parameters:
    ///   - answer: Has the AI answer the conversation.
    ///   - start: Makes the conversation, before the first answer.
    ///   - lookUp: Finds what the AI asks for.
    func run(
        answer: (AssistantConversation) -> AsyncThrowingStream<AssistantClient.Event, any Error>,
        start: () async -> AssistantConversation?,
        lookUp: (AssistantCall) async -> AssistantCallResult
    ) async {
        guard phase == .working else { return }
        if conversation == nil { conversation = await start() }
        do {
            for _ in 0..<Self.maximumSteps {
                guard let asked = conversation else { throw AssistantError.unavailable }
                itemsBeforeStep = items.count
                guard let answer = try await receive(answer(asked)) else { return }
                quota = answer.quota
                conversation?.append(answer)
                if answer.calls.isEmpty {
                    phase = .finished(isTruncated: answer.truncated)
                    return
                }
                var results: [AssistantCallResult] = []
                for call in answer.calls {
                    if let activity = Activity(call.request) { add(.activity(activity)) }
                    results.append(await lookUp(call))
                }
                conversation?.append(results)
            }
            throw AssistantError.unavailable
        } catch let error as AssistantError {
            phase = .failed(error)
        } catch {
            // The card was closed.
        }
    }

    /// - Returns: `nil` when the task was cancelled.
    private func receive(_ events: AsyncThrowingStream<AssistantClient.Event, any Error>) async throws -> AssistantAnswer? {
        for try await event in events {
            switch event {
            case .text(let piece): append(piece)
            case .calculating: add(.activity(.calculating))
            case .picture(let data): if let picture = UIImage(data: data) { add(.picture(picture)) }
            case .finished(let answer): return answer
            }
        }
        return nil
    }

    private func append(_ piece: String) {
        if let last = items.indices.last, last >= itemsBeforeStep, case .text(let text) = items[last].content {
            items[last].content = .text(text + piece)
        } else {
            let start = piece.drop(while: \.isWhitespace)
            if !start.isEmpty { add(.text(String(start))) }
        }
    }

    private func add(_ content: Item.Content) {
        // Several calculations in a row are one to the reader.
        if content == .activity(.calculating), items.last?.content == content { return }
        items.append(Item(id: nextID, content: content))
        nextID += 1
    }
}

private extension AssistantChat.Activity {
    init?(_ request: AssistantCall.Request) {
        switch request {
        case .viewPages(let pages): self = .viewing(pages)
        case .search(let query): self = .searching(query)
        case .unknown: return nil
        }
    }
}
