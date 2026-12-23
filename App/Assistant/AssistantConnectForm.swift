import SwiftUI

/// Takes the access link that connects the app to a backend.
struct AssistantConnectForm: View {
    @Environment(AssistantModel.self) private var assistant
    @State private var accessLink = ""
    @State private var isConnecting = false
    @State private var failure: String?

    static let privacyNote = "When you ask the AI, what you circle, its page and other pages of that notebook the AI needs are sent through the server of your access link to Claude by Anthropic, which may keep them for up to 30 days. Nothing is sent until you ask."

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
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
