import SwiftUI

/// The settings of the app: whether it uses the AI, also in the background, and the access to it.
struct SettingsSheet: View {
    @Environment(AssistantModel.self) private var assistant
    @Environment(BackgroundReader.self) private var reader
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var assistant = assistant

        NavigationStack {
            Form {
                Section {
                    Toggle("Use AI", isOn: Binding { assistant.isWanted == true } set: { assistant.isWanted = $0 })
                } footer: {
                    Text("Without the AI, Lined hides everything that belongs to it and sends nothing.")
                }
                if assistant.isWanted == true {
                    Section {
                        Toggle("Use AI in the Background", isOn: $assistant.worksInBackground)
                        if assistant.backgroundConnection != nil {
                            LabeledContent("Your notebooks", value: progress)
                        }
                    } footer: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("**On:** The AI reads all your notebooks ahead of time and notes what is on each page, your handwriting included. When you ask something, it already knows, say, that the rule for the exercise on page 38 is on page 9. Each page is sent once, and again after you change it. A hundred pages use about as much of your month as twenty questions.")
                            Text("**Off:** Pages are sent only when you ask. The AI then sees the page you circled on and has to look for others itself. That can take longer, and it can miss what you wrote by hand elsewhere.")
                        }
                    }
                    access
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", role: .confirm) { dismiss() }
                }
            }
        }
    }

    private var progress: String {
        switch reader.failure {
        case .quotaExceeded: "Paused to leave enough for your questions"
        case .offline: "Waiting for a connection"
        case .some: "Paused, trying again later"
        case nil: reader.pagesLeft > 0 ? "Reading, \(reader.pagesLeft) \(reader.pagesLeft == 1 ? "page" : "pages") left" : "Up to date"
        }
    }

    private var access: some View {
        Section {
            if let connection = assistant.connection {
                LabeledContent("Connected to", value: connection.baseURL.host() ?? "")
                if let quota = assistant.quota {
                    LabeledContent("Left this month", value: quota.remaining.formatted(.percent.precision(.fractionLength(0))))
                }
                Button("Disconnect", role: .destructive, action: assistant.disconnect)
            } else {
                AssistantConnectForm().padding(.vertical, 6)
            }
        } header: {
            Text("Access")
        } footer: {
            AssistantPrivacyNote()
        }
        .task { await assistant.refreshQuota() }
    }
}
