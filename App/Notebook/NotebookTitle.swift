import LinedModel
import SwiftUI
import UIKit

/// The notebook's name at the top of the editor. A tap opens it for renaming, and in test builds
/// offers a diagnostics report as well.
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
    @State private var isPreparingReport = false
    @State private var reportFailure: String?
    @State private var shareAnchor = ShareAnchor()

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

            if let log = DiagnosticsLog.shared {
                Button {
                    shareReport(from: log)
                } label: {
                    HStack {
                        Label("Share Diagnostics", systemImage: "stethoscope")
                        Spacer()
                        if isPreparingReport {
                            ProgressView()
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(isPreparingReport)
                .background(.fill.tertiary, in: .rect(cornerRadius: Metrics.cornerRadius))
                .background { ShareAnchorView(anchor: shareAnchor) }
            }
        }
        .padding(16)
        .frame(width: Metrics.width)
        .onAppear { name = title }
        .onDisappear(perform: commitName)
        .alert("The report could not be made", isPresented: $reportFailure.isPresent) {
            Button("OK") {}
        } message: {
            Text(reportFailure ?? "")
        }
    }

    private func commitName() {
        let newTitle = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newTitle.isEmpty, newTitle != title else { return }
        rename(newTitle)
    }

    private func shareReport(from log: DiagnosticsLog) {
        isPreparingReport = true
        Task {
            defer { isPreparingReport = false }
            do {
                let archive = try await DiagnosticsReport.archive(of: session, titled: title, log: log)
                shareAnchor.share(archive)
            } catch {
                reportFailure = ErrorMessage.text(for: error)
            }
        }
    }
}

/// A view that the share sheet comes out of.
@MainActor
private final class ShareAnchor {
    let view = UIView()

    func share(_ url: URL) {
        guard let presenter = view.nearestViewController else { return }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = view.bounds
        presenter.present(sheet, animated: true)
    }
}

private struct ShareAnchorView: UIViewRepresentable {
    let anchor: ShareAnchor

    func makeUIView(context: Context) -> UIView { anchor.view }
    func updateUIView(_ view: UIView, context: Context) {}
}

private extension UIView {
    var nearestViewController: UIViewController? {
        sequence(first: self as UIResponder, next: \.next).first { $0 is UIViewController } as? UIViewController
    }
}
