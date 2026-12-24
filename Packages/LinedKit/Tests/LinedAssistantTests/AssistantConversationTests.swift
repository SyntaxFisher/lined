import Foundation
import Testing
@testable import LinedAssistant

struct AssistantConversationTests {
    private var conversation = AssistantConversation(
        notebookTitle: "Analysis", pageCount: 9, summaries: [AssistantPageSummary(page: 3, text: "Limits")], region: Data([1]), page: AssistantPage(page: 7, picture: Data([2]))
    )
    private let call = AssistantCall(id: "a", request: .viewPages([3]))

    private func answer(_ content: String, calls: [AssistantCall] = [], container: String? = nil) -> AssistantAnswer {
        let quota = Quota(remaining: 1, resetsAt: .now)
        return AssistantAnswer(quota: quota, truncated: false, calls: calls, content: content, container: container)
    }

    @Test mutating func isSentAsTheBackendReadsIt() throws {
        conversation.append(answer("[1]", calls: [call], container: "c1"))
        conversation.append([AssistantCallResult(call: call, text: "found", pages: [AssistantPage(page: 3, picture: Data([3]))])])
        conversation.append(answer("[2]"))
        conversation.ask("Why?")

        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let sent = String(decoding: try encoder.encode(conversation), as: UTF8.self)
        #expect(sent == """
        {"container":"c1","entries":[\
        {"kind":"passage","page":7,"picture":"Ag==","region":"AQ=="},\
        {"content":"[1]","kind":"answer"},\
        {"kind":"results","results":[{"call":"a","pages":[{"page":3,"picture":"Aw=="}],"text":"found"}]},\
        {"content":"[2]","kind":"answer"},\
        {"kind":"question","text":"Why?"}],\
        "notebook":{"pageCount":9,"summaries":[{"page":3,"text":"Limits"}],"title":"Analysis"}}
        """)
    }

    @Test mutating func aNewQuestionForgetsWhatWasLeftUnanswered() {
        conversation.append(answer("[1]"))
        let settled = conversation
        conversation.ask("Declined?")
        conversation.append(answer("[2]", calls: [call]))
        conversation.append([AssistantCallResult(call: call)])
        conversation.ask("Why?")
        #expect(conversation.entries == settled.entries + [.question("Why?")])
    }

    @Test mutating func aQuestionCanFollowAPassageThatWasNeverExplained() {
        conversation.ask("Why?")
        #expect(conversation.entries.count == 2)
    }
}
