import LinedModel
import LinedRendering
import SwiftUI

/// All pages of a notebook as thumbnails, for jumping to a page, reordering pages and adding pages at
/// the end, and for exporting, copying and deleting one page or several that are selected.
struct PageOverview: View {
    let session: NotebookSession

    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment
    @Environment(LibraryModel.self) private var library
    @State private var isSelecting = false
    @State private var selection: Set<Page.ID> = []
    @State private var isConfirmingDeletion = false
    @State private var sharing = FileSharing()
    /// The page whose context menu asked for an export, or `nil` when the tool bar did.
    @State private var exportedPage: Page.ID?
    /// How many pages were copied a moment ago.
    @State private var copiedCount: Int?

    private let columns = [GridItem(.adaptive(minimum: 140, maximum: 180), spacing: 24)]

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 24) {
                        ForEach(session.pages) { page in
                            cell(for: page)
                        }
                        .reorderable()
                        if !isSelecting {
                            AddPageMenu(session: session, placement: .atEnd) {
                                NewPageCell(pageSize: session.pageBefore(.atEnd).successor().size)
                            }
                            .buttonStyle(.plain)
                            .id(Self.newPageID)
                        }
                    }
                    .padding(24)
                    .reorderContainer(for: Page.self) { difference in
                        let successor: Page.ID? = switch difference.destination.position {
                        case .before(let pageID): pageID
                        case .end: nil
                        }
                        Task { await session.movePages(difference.sources, before: successor) }
                    }
                }
                .onAppear {
                    proxy.scrollTo(session.currentPage.id, anchor: .center)
                }
                .onChange(of: session.pages) { old, new in
                    selection.formIntersection(new.map(\.id))
                    if new.count > old.count, new.last?.id != old.last?.id {
                        withAnimation { proxy.scrollTo(Self.newPageID, anchor: .bottom) }
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                // The share sheet for selected pages comes out from beneath the tool bar's buttons.
                Color.clear
                    .frame(width: 120, height: 1)
                    .shareAnchor(sharing, isActive: exportedPage == nil)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottom) { copyConfirmation }
            .progressOverlay("Exporting…", isShown: sharing.isPreparing)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .sharingFailureAlert("The pages could not be exported", for: sharing)
            .alert(selection.count == 1 ? "Delete Page?" : "Delete \(selection.count) Pages?", isPresented: $isConfirmingDeletion) {
                Button("Delete", role: .destructive) {
                    let pageIDs = selection
                    endSelection()
                    Task { await session.deletePages(pageIDs) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This can't be undone.")
            }
        }
    }

    private func cell(for page: Page) -> some View {
        let index = session.document.index(of: page.id) ?? 0
        return Button {
            if isSelecting {
                if selection.remove(page.id) == nil {
                    selection.insert(page.id)
                }
            } else {
                session.showPage(page.id)
                dismiss()
            }
        } label: {
            PageThumbnailCell(
                session: session,
                page: page,
                number: index + 1,
                isCurrent: index == session.currentPageIndex,
                isSelected: isSelecting ? selection.contains(page.id) : nil
            )
        }
        .buttonStyle(.plain)
        .shareAnchor(sharing, isActive: exportedPage == page.id)
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { copy([page.id]) }
            PastePagesButton(clipboard: environment.pageClipboard, session: session, placement: .after(page.id))
            Button("Export as PDF", systemImage: "square.and.arrow.up") {
                exportedPage = page.id
                export([page.id])
            }
            Divider()
            Button("Delete Page", systemImage: "trash", role: .destructive) {
                Task { await session.deletePages([page.id]) }
            }
            .disabled(session.pages.count == 1)
        }
        .id(page.id)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                let isAllSelected = selection.count == session.pages.count
                Button(isAllSelected ? "Deselect All" : "Select All") {
                    selection = isAllSelected ? [] : Set(session.pages.map(\.id))
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Export as PDF", systemImage: "square.and.arrow.up") {
                    exportedPage = nil
                    export(selection)
                }
                .disabled(selection.isEmpty || sharing.isPreparing)
                Button("Copy", systemImage: "doc.on.doc") { copy(selection) }
                    .disabled(selection.isEmpty)
                // A notebook always has a page.
                Button("Delete", systemImage: "trash", role: .destructive) { isConfirmingDeletion = true }
                    .disabled(selection.isEmpty || selection.count == session.pages.count)
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done", role: .confirm) { endSelection() }
            }
        } else {
            ToolbarItem(placement: .topBarLeading) {
                Button("Select") { isSelecting = true }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
    }

    @ViewBuilder private var copyConfirmation: some View {
        if let copiedCount {
            Label(
                copiedCount == 1 ? "Page copied. Paste it from any Add Page menu." : "\(copiedCount) pages copied. Paste them from any Add Page menu.",
                systemImage: "checkmark"
            )
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .glassEffect(.regular, in: .capsule)
            .padding(.bottom, 20)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .task(id: environment.pageClipboard.revision) {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                withAnimation { self.copiedCount = nil }
            }
        }
    }

    private var title: String {
        if isSelecting {
            return selection.isEmpty ? String(localized: "Select Pages") : String(localized: "\(selection.count) Selected")
        }
        return String(localized: "Pages")
    }

    private func endSelection() {
        isSelecting = false
        selection = []
    }

    private func copy(_ pageIDs: Set<Page.ID>) {
        Task {
            do {
                environment.pageClipboard.pages = try await session.copyPages(pageIDs)
                endSelection()
                withAnimation { copiedCount = pageIDs.count }
                AccessibilityNotification.Announcement("Copied").post()
            } catch {
                sharing.failureMessage = ErrorMessage.text(for: error)
            }
        }
    }

    private func export(_ pageIDs: Set<Page.ID>) {
        let notebook = library.library.notebook(session.notebookID)?.title ?? ""
        let title = if pageIDs.count == session.pages.count {
            notebook
        } else if pageIDs.count == 1, let index = pageIDs.first.flatMap(session.document.index) {
            String(localized: "\(notebook) - Page \(index + 1)")
        } else {
            String(localized: "\(notebook) - \(pageIDs.count) Pages")
        }
        sharing.share { [session] in try await session.exportPDF(of: pageIDs, titled: title) }
    }
}

private extension PageOverview {
    static let newPageID = "new-page"
}

/// An outline of the page that would come next, in its size, offering to add it.
private struct NewPageCell: View {
    let pageSize: PageSize

    var body: some View {
        VStack(spacing: 8) {
            RoundedRectangle(cornerRadius: PagePicture.cornerRadius * 2)
                .strokeBorder(.tint, style: StrokeStyle(lineWidth: 2, dash: [7, 6]))
                .overlay {
                    Image(systemName: "plus")
                        .font(.title2.weight(.medium))
                        .foregroundStyle(.tint)
                }
                .aspectRatio(pageSize.width / pageSize.height, contentMode: .fit)
                .frame(height: 190)
            // Keeps the outline level with the pages, which carry their number below.
            Text(verbatim: " ")
                .font(.footnote)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Add Page")
        .accessibilityAddTraits(.isButton)
    }
}

private struct PageThumbnailCell: View {
    let session: NotebookSession
    let page: Page
    let number: Int
    let isCurrent: Bool
    /// `nil` outside of selecting.
    let isSelected: Bool?

    @Environment(\.colorScheme) private var colorScheme
    @State private var thumbnail: CGImage?

    private struct Request: Equatable {
        let revision: Int?
        let appearance: PaperAppearance
    }

    var body: some View {
        let appearance = PaperAppearance(colorScheme)
        VStack(spacing: 8) {
            PagePicture(image: thumbnail, aspectRatio: page.size.width / page.size.height, paper: session.paperAppearance(of: page, in: appearance))
                .overlay {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: PagePicture.cornerRadius)
                            .strokeBorder(.tint, lineWidth: 3)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if let isSelected {
                        SelectionMark(isSelected: isSelected)
                            .offset(x: 6, y: 6)
                    }
                }
                .frame(height: 190)
            Text("\(number)")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(number)")
        .accessibilityAddTraits(isSelected ?? isCurrent ? [.isButton, .isSelected] : .isButton)
        .task(id: Request(revision: session.inkRevisions[page.id], appearance: appearance)) {
            thumbnail = await session.thumbnail(for: page, appearance: appearance)
        }
    }
}
