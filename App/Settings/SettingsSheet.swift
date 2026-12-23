import SwiftUI

/// The settings of the app: whether it uses the AI, and the access to it.
struct SettingsSheet: View {
    @Environment(AssistantModel.self) private var assistant
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Use AI", isOn: Binding { assistant.isWanted == true } set: { assistant.isWanted = $0 })
                } footer: {
                    Text("Without the AI, Lined hides everything that belongs to it and sends nothing.")
                }
                if assistant.isWanted == true {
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
            Text(AssistantConnectForm.privacyNote)
        }
        .task { await assistant.refreshQuota() }
    }
}
