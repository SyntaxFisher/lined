import LinedModel
import SwiftUI

/// The notebook's name at the top of the editor. A tap opens it for renaming.
struct NotebookTitle: View {
    let session: NotebookSession

    @Environment(LibraryModel.self) private var library
    @State private var isShowingMenu = false

    var body: some View {
        Button {
            isShowingMenu = true
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint("Rename the notebook")
        .popover(isPresented: $isShowingMenu, arrowEdge: .top) {
            NotebookTitleMenu(session: session, title: title) { newTitle in
                library.perform { try library.rename(.notebook(session.notebookID), to: newTitle) }
            }
            .presentationCompactAdaptation(.popover)
        }
    }

    private var title: String {
        library.library.notebook(session.notebookID)?.title ?? ""
    }
}

private struct NotebookTitleMenu: View {
    let session: NotebookSession
    let title: String
    let rename: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    private enum Metrics {
        static let width: CGFloat = 360
        static let cornerRadius: CGFloat = 16
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                TextField("Name", text: $name)
                    .font(.title3.weight(.semibold))
                    .submitLabel(.done)
                    .onSubmit { dismiss() }
                if !name.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") { name = "" }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .font(.title3)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(.fill.tertiary, in: .rect(cornerRadius: Metrics.cornerRadius))
        }
        .padding(16)
        .frame(width: Metrics.width)
        .onAppear { name = title }
        .onDisappear(perform: commitName)
    }

    private func commitName() {
        let newTitle = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newTitle.isEmpty, newTitle != title else { return }
        rename(newTitle)
    }
}
