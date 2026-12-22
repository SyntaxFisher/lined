import Observation
import SwiftUI
import UIKit

/// Makes a file and offers it in the share sheet, which comes out of the view with the
/// `shareAnchor(_:)` of this object.
@Observable
final class FileSharing {
    private(set) var isPreparing = false
    var failureMessage: String?
    @ObservationIgnored fileprivate let anchor = UIView()

    /// - Parameter makeFile: Writes the file. While it runs, further requests are ignored.
    func share(_ makeFile: @escaping () async throws -> URL) {
        guard !isPreparing else { return }
        isPreparing = true
        Task {
            defer { isPreparing = false }
            do {
                present(try await makeFile())
            } catch {
                failureMessage = ErrorMessage.text(for: error)
            }
        }
    }

    private func present(_ file: URL) {
        // The view may have left the screen while the file was made.
        guard anchor.window != nil, let presenter = anchor.nearestViewController else { return }
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = anchor
        sheet.popoverPresentationController?.sourceRect = anchor.bounds
        // Beside the anchor the sheet would cover the buttons next to it.
        sheet.popoverPresentationController?.permittedArrowDirections = [.up, .down]
        presenter.present(sheet, animated: true)
    }
}

extension View {
    /// Makes this view the one that the share sheet comes out of. Only one view at a time can be.
    @ViewBuilder func shareAnchor(_ sharing: FileSharing, isActive: Bool = true) -> some View {
        background {
            if isActive {
                ShareAnchorView(anchor: sharing.anchor)
            }
        }
    }

    /// Reports a file that could not be made.
    func sharingFailureAlert(_ title: LocalizedStringKey, for sharing: FileSharing) -> some View {
        modifier(SharingFailureAlert(title: title, sharing: sharing))
    }

    /// Shows that something takes a moment, above the view it happens in.
    func progressOverlay(_ title: LocalizedStringKey, isShown: Bool) -> some View {
        overlay {
            if isShown {
                ProgressView(title)
                    .padding(24)
                    .background(.regularMaterial, in: .rect(cornerRadius: 16))
            }
        }
    }
}

private struct SharingFailureAlert: ViewModifier {
    let title: LocalizedStringKey
    @Bindable var sharing: FileSharing

    func body(content: Content) -> some View {
        content.alert(title, isPresented: $sharing.failureMessage.isPresent) {
            Button("OK") {}
        } message: {
            Text(sharing.failureMessage ?? "")
        }
    }
}

private struct ShareAnchorView: UIViewRepresentable {
    let anchor: UIView

    func makeUIView(context: Context) -> UIView {
        // A representable owns the view it returns, so the anchor goes into a view of its own.
        let container = UIView()
        anchor.frame = container.bounds
        anchor.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(anchor)
        container.isUserInteractionEnabled = false
        return container
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

private extension UIView {
    var nearestViewController: UIViewController? {
        sequence(first: self as UIResponder, next: \.next).first { $0 is UIViewController } as? UIViewController
    }
}
