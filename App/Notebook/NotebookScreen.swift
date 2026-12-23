import LinedModel
import LinedRendering
import SwiftUI

/// Opens a notebook and shows its editor.
struct NotebookScreen: View {
    let notebookID: Notebook.ID

    @Environment(AppEnvironment.self) private var environment
    @State private var session: NotebookSession?
    @State private var failure: String?

    var body: some View {
        Group {
            if let session {
                NotebookEditor(session: session)
            } else if let failure {
                ContentUnavailableView(
                    "This notebook can't be opened",
                    systemImage: "exclamationmark.triangle",
                    description: Text(failure)
                )
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: PagedCanvasView.deskColor))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard session == nil else { return }
            do {
                session = try await environment.openNotebook(notebookID)
            } catch {
                failure = ErrorMessage.text(for: error)
            }
        }
    }
}

private struct NotebookEditor: View {
    @Bindable var session: NotebookSession

    @Environment(AppEnvironment.self) private var environment
    @Environment(LibraryModel.self) private var library
    @Environment(LibraryNavigator.self) private var navigator
    @Environment(AssistantModel.self) private var assistant
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @State private var isShowingPages = false
    @State private var toolBar = ToolBarModel()
    @State private var circled: CircledPassage?

    var body: some View {
        canvas
            .overlay {
                FloatingToolBar(model: toolBar, paper: session.paperAppearance(of: session.currentPage, in: PaperAppearance(colorScheme)))
            }
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    NotebookTitle(session: session)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Undo", systemImage: "arrow.uturn.backward", action: session.undo)
                        .disabled(!session.canUndo)
                        .keyboardShortcut("z", modifiers: .command)
                    Button("Redo", systemImage: "arrow.uturn.forward", action: session.redo)
                        .disabled(!session.canRedo)
                        .keyboardShortcut("z", modifiers: [.command, .shift])
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItemGroup(placement: .topBarTrailing) {
                    AddPageMenu(session: session)
                    Button {
                        isShowingPages = true
                    } label: {
                        Text("\(session.currentPageIndex + 1) of \(session.pages.count)")
                            .monospacedDigit()
                    }
                    .accessibilityLabel("Pages")
                    .accessibilityValue("Page \(session.currentPageIndex + 1) of \(session.pages.count)")
                }
            }
            .sheet(isPresented: $isShowingPages) {
                PageOverview(session: session)
            }
            .progressOverlay("Importing…", isShown: session.isImporting)
            .alert("The PDF could not be imported", isPresented: $session.importFailureMessage.isPresent) {
                Button("OK") {}
            } message: {
                Text(session.importFailureMessage ?? "")
            }
            .alert("Your changes could not be saved", isPresented: $session.failureMessage.isPresent) {
                Button("OK") {}
            } message: {
                Text(session.failureMessage ?? "")
            }
            .onChange(of: navigator.pdfsForOpenNotebook, initial: true) { _, urls in
                guard !urls.isEmpty else { return }
                navigator.pdfsForOpenNotebook = []
                Task {
                    await session.importPDFs(from: urls)
                    urls.forEach(SharedPDF.discard)
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    Task { await session.save() }
                }
            }
            .onChange(of: assistant.isWanted, initial: true) { _, isWanted in
                toolBar.offersAI = isWanted == true
            }
            .onChange(of: circled) { _, passage in
                // Who has read an explanation goes on writing.
                if passage == nil, toolBar.settings.tool == .explain {
                    toolBar.settings.selectPreviousTool()
                }
            }
            .onDisappear {
                Task { await session.save() }
            }
    }

    private var canvas: some View {
        NotebookCanvas(
            session: session,
            tools: toolBar.settings,
            showsCircle: circled != nil,
            onToolBegin: {
                // Writing takes the options out of the way.
                if toolBar.isShowingOptions {
                    toolBar.isShowingOptions = false
                }
            },
            onEraseEnd: { toolBar.settings.finishErasing() },
            onCircle: { circled = $0 },
            onPencilShortcut: { shortcut in
                toolBar.perform(shortcut)
                if toolBar.settings.tool != .explain {
                    circled = nil
                }
            }
        )
        .popover(item: $circled, attachmentAnchor: .rect(.rect(circled?.place ?? .zero)), arrowEdge: .top) { passage in
            AssistantCard(passage: passage, session: session, notebookTitle: title)
                .environment(assistant)
        }
        // The canvas keeps its size when a keyboard comes up: PencilKit drops a lasso selection
        // whenever its view is resized.
        .ignoresSafeArea(.all, edges: [.horizontal, .bottom])
    }

    private var title: String {
        library.library.notebook(session.notebookID)?.title ?? ""
    }
}

/// Adds pages: a page of paper, the pages of a PDF, or pages that were copied.
struct AddPageMenu<Label: View>: View {
    let session: NotebookSession
    var placement = NotebookSession.PagePlacement.afterCurrentPage
    @ViewBuilder let label: Label

    @Environment(AppEnvironment.self) private var environment
    @State private var isChoosingPDF = false

    var body: some View {
        Menu {
            ForEach(PaperTemplate.allCases, id: \.self) { template in
                Button(template.displayName, systemImage: template.symbolName) {
                    Task { await session.addPage(template: template, placement: placement) }
                }
            }
            Divider()
            Button("Import PDF…", systemImage: "arrow.down.doc") { isChoosingPDF = true }
            PastePagesButton(clipboard: environment.pageClipboard, session: session, placement: placement)
        } label: {
            label
        }
        .fileImporter(isPresented: $isChoosingPDF, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                Task { await session.importPDFs(from: urls, placement: placement) }
            }
        }
    }
}

/// Pastes the pages that were copied. Shows only when there are any.
struct PastePagesButton: View {
    let clipboard: PageClipboard
    let session: NotebookSession
    let placement: NotebookSession.PagePlacement

    var body: some View {
        if let copied = clipboard.pages {
            Button(copied.items.count == 1 ? "Paste Page" : "Paste \(copied.items.count) Pages", systemImage: "doc.on.clipboard") {
                Task { await session.pastePages(copied, placement: placement) }
            }
        }
    }
}

extension AddPageMenu where Label == SwiftUI.Label<Text, Image> {
    /// The tool bar button, which adds pages after the current one.
    init(session: NotebookSession) {
        self.init(session: session) {
            SwiftUI.Label("Add Page", systemImage: "plus.rectangle.portrait")
        }
    }
}
