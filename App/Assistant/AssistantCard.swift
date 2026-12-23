import LinedAssistant
import SwiftUI

/// The card beside a circled passage that explains it and takes further questions. Without access to
/// the AI it asks for that first.
struct AssistantCard: View {
    let passage: CircledPassage
    let session: NotebookSession
    let notebookTitle: String

    @Environment(AssistantModel.self) private var assistant

    private static let width: CGFloat = 420

    var body: some View {
        Group {
            if assistant.connection == nil {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Connect the AI").font(.headline)
                    Text(AssistantConnectForm.privacyNote).font(.subheadline)
                    AssistantConnectForm()
                }
                .padding(16)
            } else {
                AssistantChatView(passage: passage, session: session, notebookTitle: notebookTitle)
            }
        }
        .frame(width: Self.width)
        .presentationCompactAdaptation(.popover)
    }
}

private struct AssistantChatView: View {
    let passage: CircledPassage
    let session: NotebookSession
    let notebookTitle: String

    @Environment(AssistantModel.self) private var assistant
    @State private var chat = AssistantChat()
    /// Counts the answers asked for. Each starts the exchange anew.
    @State private var turn = 0
    @State private var question = ""
    @State private var contentHeight: CGFloat = 0

    private static let maximumContentHeight: CGFloat = 480
    private static let padding: CGFloat = 16
    /// Below this share of the month, the card says what is left.
    private static let scarceQuota = 0.1

    var body: some View {
        VStack(spacing: 0) {
            conversation
            questionField
        }
        .task(id: turn) {
            guard let client = assistant.client else { return }
            await chat.run(answer: client.answer) {
                await session.conversation(about: passage, notebookTitle: notebookTitle)
            } lookUp: { call in
                await session.lookUp(call)
            }
        }
    }

    private var conversation: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(chat.items) { item in
                        AssistantChatItemView(content: item.content, isInProgress: chat.phase == .working && item.id == chat.items.last?.id)
                            .id(item.id)
                    }
                    ending
                }
                .padding(.horizontal, Self.padding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
                    contentHeight = height
                    // The latest question moves to the top as its answer grows below it.
                    if chat.phase == .working, let latest = chat.items.last(where: \.isQuestion) {
                        scroll.scrollTo(latest.id, anchor: .top)
                    }
                }
            }
            .contentMargins(.vertical, Self.padding, for: .scrollContent)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(contentHeight + 2 * Self.padding, Self.maximumContentHeight))
        }
    }

    @ViewBuilder private var ending: some View {
        switch chat.phase {
        case .working:
            switch chat.items.last?.content {
            case nil: AssistantProgressRow("Reading what you circled…")
            case .question, .picture: AssistantProgressRow("Thinking…")
            case .text, .activity: EmptyView()
            }
        case .finished(isTruncated: true):
            Text("The answer was too long and ends here.").font(.footnote).foregroundStyle(.secondary)
        case .finished:
            if let quota = chat.quota, quota.remaining < Self.scarceQuota {
                Text("\(quota.remaining.formatted(.percent.precision(.fractionLength(0)))) of this month's AI left")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        case .failed(let error):
            Label(ErrorMessage.text(for: error), systemImage: "exclamationmark.triangle")
            if error.isWorthRetrying {
                Button("Try Again") {
                    chat.prepareRetry()
                    turn += 1
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var questionField: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask a question", text: $question, axis: .vertical)
                .lineLimit(1...4)
                .onSubmit(ask)
                .submitLabel(.send)
                .padding(.vertical, 6)
            Button(action: ask) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 28))
                    .symbolRenderingMode(.hierarchical)
            }
            .buttonStyle(.plain)
            .foregroundStyle(canSend ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            .disabled(!canSend)
            .accessibilityLabel("Send")
        }
        .padding(.leading, 14)
        .padding([.vertical, .trailing], 4)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 20))
        .padding([.horizontal, .bottom], 12)
        .padding(.top, 4)
    }

    private var canSend: Bool {
        chat.canAsk && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func ask() {
        guard canSend else { return }
        chat.ask(question.trimmingCharacters(in: .whitespacesAndNewlines))
        question = ""
        turn += 1
    }
}

private struct AssistantChatItemView: View {
    let content: AssistantChat.Item.Content
    /// Whether the AI is still at it.
    let isInProgress: Bool

    var body: some View {
        switch content {
        case .question(let text):
            Text(text)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.tint.opacity(0.14), in: .rect(cornerRadius: 16))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 48)
        case .text(let text):
            Text(Self.styled(text))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .activity(let activity):
            if isInProgress {
                AssistantProgressRow(activity.progressDescription)
            } else {
                Label(activity.description, systemImage: activity.symbolName)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        case .picture(let picture):
            Image(uiImage: picture)
                .resizable()
                .scaledToFit()
                .clipShape(.rect(cornerRadius: 10))
                .accessibilityLabel("Diagram")
        }
    }

    /// Bold and italics of Markdown, with the line breaks as they are.
    private static func styled(_ markdown: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible
        )
        return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
    }
}

private struct AssistantProgressRow: View {
    private let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text).foregroundStyle(.secondary)
        }
    }
}

private extension AssistantChat.Item {
    var isQuestion: Bool {
        if case .question = content { true } else { false }
    }
}

private extension AssistantChat.Activity {
    var progressDescription: String {
        switch self {
        case .viewing(let pages): "Looking at \(Self.name(of: pages))…"
        case .searching(let query): "Searching for “\(query)”…"
        case .calculating: "Calculating…"
        }
    }

    var description: String {
        switch self {
        case .viewing(let pages): "Looked at \(Self.name(of: pages))"
        case .searching(let query): "Searched for “\(query)”"
        case .calculating: "Calculated"
        }
    }

    var symbolName: String {
        switch self {
        case .viewing: "doc.text.magnifyingglass"
        case .searching: "magnifyingglass"
        case .calculating: "function"
        }
    }

    private static func name(of pages: [Int]) -> String {
        (pages.count == 1 ? "page " : "pages ") + PageRanges.description(of: pages.sorted())
    }
}

private extension AssistantError {
    var isWorthRetrying: Bool {
        switch self {
        case .busy, .unavailable, .offline: true
        case .unauthorized, .quotaExceeded, .declined, .tooLong: false
        }
    }
}
