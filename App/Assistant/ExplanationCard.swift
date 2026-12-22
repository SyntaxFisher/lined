import LinedAssistant
import SwiftUI

/// The card beside a circled passage that explains it. Without access to the AI it asks for that first.
struct ExplanationCard: View {
    let passage: CircledPassage
    let session: NotebookSession

    @Environment(AssistantModel.self) private var assistant

    private static let width: CGFloat = 380

    var body: some View {
        Group {
            if assistant.connection == nil {
                AssistantConnectForm()
            } else {
                ExplanationView(passage: passage, session: session)
            }
        }
        .frame(width: Self.width)
        .presentationCompactAdaptation(.popover)
    }
}

private struct ExplanationView: View {
    let passage: CircledPassage
    let session: NotebookSession

    @Environment(AssistantModel.self) private var assistant
    @State private var explanation = Explanation()
    @State private var attempt = 0
    @State private var textHeight: CGFloat = 0

    private static let maximumTextHeight: CGFloat = 420

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch explanation.phase {
            case .waiting:
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Reading what you circled…").foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            case .writing, .finished:
                text
            case .failed(let error):
                if !explanation.text.isEmpty { text }
                Label(ErrorMessage.text(for: error), systemImage: "exclamationmark.triangle")
                if error.isWorthRetrying {
                    Button("Try Again") { attempt += 1 }
                        .buttonStyle(.bordered)
                }
            }
            if explanation.phase == .finished(isTruncated: true) {
                Text("The explanation was too long and ends here.").font(.footnote).foregroundStyle(.secondary)
            }
            footer
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: attempt) {
            await explanation.run(with: assistant) { await session.pictures(of: passage) }
        }
    }

    private var text: some View {
        ScrollView {
            Text(Self.styled(explanation.text))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { textHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(textHeight, Self.maximumTextHeight))
    }

    private var footer: some View {
        HStack {
            if let quota = assistant.quota {
                Text("\(quota.remaining.formatted(.percent.precision(.fractionLength(0)))) left this month")
            }
            Spacer()
            Menu {
                Button("Disconnect", systemImage: "xmark.circle", role: .destructive, action: assistant.disconnect)
            } label: {
                Image(systemName: "ellipsis").frame(width: 32, height: 24).contentShape(.rect)
            }
            .accessibilityLabel("More")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    /// Bold and italics of Markdown, with the line breaks as they are.
    private static func styled(_ markdown: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible
        )
        return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
    }
}

/// Takes the access link that connects the app to a backend.
private struct AssistantConnectForm: View {
    @Environment(AssistantModel.self) private var assistant
    @State private var accessLink = ""
    @State private var isConnecting = false
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect the AI").font(.headline)
            Text("Paste the access link you were given. What you circle and its page are then sent through that server to Claude by Anthropic, which may keep them for up to 30 days. Nothing else leaves your iPad.")
                .font(.subheadline)
            HStack {
                SecureField("Access link", text: $accessLink)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(connect)
                PasteButton(payloadType: String.self) { texts in
                    accessLink = texts.first ?? ""
                    connect()
                }
                .labelStyle(.iconOnly)
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle").font(.footnote)
            }
            Button(action: connect) {
                Group {
                    if isConnecting { ProgressView() } else { Text("Connect") }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(accessLink.isEmpty || isConnecting)
        }
        .padding(16)
    }

    private func connect() {
        guard !accessLink.isEmpty, !isConnecting else { return }
        isConnecting = true
        failure = nil
        Task {
            do {
                try await assistant.connect(with: accessLink)
            } catch {
                failure = ErrorMessage.text(for: error)
            }
            isConnecting = false
        }
    }
}

private extension AssistantError {
    var isWorthRetrying: Bool {
        switch self {
        case .busy, .unavailable, .offline: true
        case .unauthorized, .quotaExceeded, .declined: false
        }
    }
}
