import LinedModel
import SwiftUI

/// The notebook's name at the top of the editor. A tap opens it for renaming and offers to export the
/// notebook, and in test builds a diagnostics report as well.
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
        .accessibilityHint("Rename or export the notebook")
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
    @State private var exporting = FileSharing()
    @State private var reporting = FileSharing()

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

            Menu {
                Button("This Page", systemImage: "doc") { export([session.currentPage.id], as: pageTitle) }
                Button("All Pages", systemImage: "doc.on.doc") { export(nil, as: currentName) }
            } label: {
                NotebookTitleRow("Export as PDF", systemImage: "square.and.arrow.up", isBusy: exporting.isPreparing)
            }
            .buttonStyle(.plain)
            .disabled(exporting.isPreparing)
            .background(.fill.tertiary, in: .rect(cornerRadius: Metrics.cornerRadius))
            .shareAnchor(exporting)
            .sharingFailureAlert("The pages could not be exported", for: exporting)

            if let log = DiagnosticsLog.shared {
                Button {
                    reporting.share { [session, title] in try await DiagnosticsReport.archive(of: session, titled: title, log: log) }
                } label: {
                    NotebookTitleRow("Share Diagnostics", systemImage: "stethoscope", isBusy: reporting.isPreparing)
                }
                .buttonStyle(.plain)
                .disabled(reporting.isPreparing)
                .background(.fill.tertiary, in: .rect(cornerRadius: Metrics.cornerRadius))
                .shareAnchor(reporting)
                .sharingFailureAlert("The report could not be made", for: reporting)
            }
        }
        .padding(16)
        .frame(width: Metrics.width)
        .onAppear { name = title }
        .onDisappear(perform: commitName)
    }

    private var newName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The name as it is typed so far, which the notebook takes when the menu closes.
    private var currentName: String { newName.isEmpty ? title : newName }

    private var pageTitle: String {
        session.pages.count == 1 ? currentName : String(localized: "\(currentName) - Page \(session.currentPageIndex + 1)")
    }

    private func export(_ pageIDs: Set<Page.ID>?, as title: String) {
        exporting.share { [session] in try await session.exportPDF(of: pageIDs, titled: title) }
    }

    private func commitName() {
        guard currentName != title else { return }
        rename(currentName)
    }
}

/// A row of the menu that does something with the notebook.
private struct NotebookTitleRow: View {
    let title: LocalizedStringKey
    let systemImage: String
    let isBusy: Bool

    init(_ title: LocalizedStringKey, systemImage: String, isBusy: Bool) {
        self.title = title
        self.systemImage = systemImage
        self.isBusy = isBusy
    }

    var body: some View {
        HStack {
            Label {
                Text(title)
            } icon: {
                Image(systemName: systemImage).frame(width: 26)
            }
            Spacer()
            if isBusy {
                ProgressView()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .contentShape(.rect)
    }
}
