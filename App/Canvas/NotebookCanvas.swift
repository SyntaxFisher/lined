import LinedModel
import SwiftUI

/// The pages of an open notebook: scrolling, zooming and handwriting.
struct NotebookCanvas: UIViewRepresentable {
    let session: NotebookSession
    let tools: ToolSettings
    /// Whether the line around a passage stays, because the passage is being explained.
    var showsCircle = false
    var onToolBegin: () -> Void = {}
    var onEraseEnd: () -> Void = {}
    var onCircle: (CircledPassage) -> Void = { _ in }
    var onPencilShortcut: (PencilShortcut) -> Void = { _ in }

    func makeUIView(context: Context) -> PagedCanvasView {
        let view = PagedCanvasView()
        view.delegate = session
        session.attach(view)
        return view
    }

    func updateUIView(_ view: PagedCanvasView, context: Context) {
        view.tools = tools
        view.onToolBegin = onToolBegin
        view.onEraseEnd = onEraseEnd
        view.onCircle = onCircle
        view.onPencilShortcut = onPencilShortcut
        if !showsCircle {
            view.clearCircle()
        }
    }
}
