import SwiftUI

/// Greets a new reader and asks whether they want the AI. It stays until they have chosen.
struct WelcomeSheet: View {
    @Environment(AssistantModel.self) private var assistant
    @State private var isConnecting = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 24) {
                    if isConnecting { connecting } else { choice }
                }
                .padding(.top, 48)
                .padding(.horizontal, 40)
            }
            .scrollBounceBehavior(.basedOnSize)
            buttons
                .controlSize(.large)
                .padding(.horizontal, 40)
                .padding(.vertical, 28)
        }
        .interactiveDismissDisabled()
        .onChange(of: assistant.connection) { _, connection in
            if connection != nil { assistant.isWanted = true }
        }
    }

    @ViewBuilder private var choice: some View {
        heading("Welcome to Lined", detail: "Your notebooks stay on your iPad. Would you like to study with AI?")
        VStack(alignment: .leading, spacing: 20) {
            point("lasso.badge.sparkles", "Circle what you don't understand", "The AI explains it beside the passage and answers your questions.")
            point("doc.text.magnifyingglass", "It reads along", "For an answer it can look at other pages of the notebook, calculate and draw.")
            point("hand.raised", "Only when you ask", "What it needs for your question is then sent to Claude by Anthropic, which may keep it for up to 30 days.")
        }
        Text("You can change this at any time in the settings.")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private var connecting: some View {
        heading("Connect the AI", detail: "Paste the access link you were given. You can also do this later.")
        AssistantConnectForm()
        Text(AssistantConnectForm.privacyNote)
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private var buttons: some View {
        if isConnecting {
            Button { assistant.isWanted = true } label: { Text("Later").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered)
        } else {
            VStack(spacing: 12) {
                Button {
                    if assistant.connection == nil { isConnecting = true } else { assistant.isWanted = true }
                } label: {
                    Text("Use AI").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button { assistant.isWanted = false } label: { Text("Continue Without AI").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
            }
        }
    }

    private func heading(_ title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.largeTitle.bold())
            Text(detail).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
    }

    private func point(_ symbolName: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbolName)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
