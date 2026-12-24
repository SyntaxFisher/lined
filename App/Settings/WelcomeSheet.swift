import SwiftUI

/// Greets a new reader and asks whether they want the AI and whether it may work in the background. It
/// stays until they have chosen.
struct WelcomeSheet: View {
    @Environment(AssistantModel.self) private var assistant
    @State private var step = Step.choice

    private enum Step {
        case choice, background, connecting
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 24) {
                    switch step {
                    case .choice: choice
                    case .background: background
                    case .connecting: connecting
                    }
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
        heading("Welcome to Lined", detail: "Your notebooks are stored on your iPad. Would you like to study with AI?")
        VStack(alignment: .leading, spacing: 20) {
            point("lasso.badge.sparkles", "Circle what you don't understand", "The AI explains it beside the passage and answers your questions.")
            point("doc.text.magnifyingglass", "It reads along", "For an answer it can look at other pages of the notebook, calculate and draw.")
            point("hand.raised", "You decide what is sent", "Pages go to Claude by Anthropic, which may keep them for up to 30 days. Next you choose whether that happens only when you ask.")
        }
        Text("You can change this at any time in the settings.")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private var background: some View {
        heading("May the AI read ahead?", detail: "It answers either way. The difference is how well it knows your notebooks.")
        VStack(alignment: .leading, spacing: 20) {
            point("books.vertical", "If it reads ahead", "It reads all your notebooks in the background and notes what is on each page, your handwriting included. When you ask something, it already knows, say, that the rule for the exercise on page 38 is on page 9.")
            point("hand.tap", "Only when you ask", "It sees the page you circled on and has to look for others itself. That can take longer, and it can miss what you wrote by hand elsewhere.")
            point("arrow.up.doc", "What reading ahead sends", "Every page once, and again after you change it. A hundred pages use about as much of your month as twenty questions.")
        }
        Text("You can change this at any time in the settings.")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private var connecting: some View {
        heading("Connect the AI", detail: "Paste the access link you were given. You can also do this later.")
        AssistantConnectForm()
        AssistantPrivacyNote()
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private var buttons: some View {
        VStack(spacing: 12) {
            switch step {
            case .choice:
                button("Use AI") { step = .background }.buttonStyle(.borderedProminent)
                button("Continue Without AI") { assistant.isWanted = false }.buttonStyle(.bordered)
            case .background:
                // Neither stands out: this is about what is sent, and both are good answers.
                button("Read Ahead") { allowBackground(true) }.buttonStyle(.bordered)
                button("Only When I Ask") { allowBackground(false) }.buttonStyle(.bordered)
            case .connecting:
                button("Later") { assistant.isWanted = true }.buttonStyle(.bordered)
            }
        }
    }

    private func button(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).frame(maxWidth: .infinity) }
    }

    private func allowBackground(_ isAllowed: Bool) {
        assistant.worksInBackground = isAllowed
        if assistant.connection == nil { step = .connecting } else { assistant.isWanted = true }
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
