import LinedInk
import LinedLayout
import LinedModel
import LinedRendering
import PencilKit
import UIKit

/// What a paged canvas needs from, and reports to, the notebook it shows.
protocol PagedCanvasDelegate: AnyObject {
    /// What the system's undo gestures and keyboard shortcuts act on while the canvas has the focus.
    var undoManager: NotebookUndoManager { get }
    /// How a page looks where paper has the given appearance. A page with colours of its own stays light.
    func paperAppearance(of page: Page, in appearance: PaperAppearance) -> PaperAppearance
    func backgroundRenderer(for page: Page, appearance: PaperAppearance) -> any PageBackgroundRenderer
    /// The stored ink of a page that comes near the viewport, in page points. The canvas shows it
    /// until it reports `canvasDidEndDisplayingInk(of:)`.
    func ink(for pageID: Page.ID) async -> [PKStroke]
    func canvasDidEndDisplayingInk(of pageID: Page.ID)
    /// The ink of these pages changed by drawing, erasing or moving strokes.
    func canvasDidChangeInk(_ changes: [PageInkChange])
    func canvasDidShowPage(at index: Int)
}

/// The commands a notebook sends to the canvas that shows it.
protocol PagedCanvasControlling: AnyObject {
    func setPages(_ pages: [Page])
    /// Reports at once the ink that the canvas would report when the writing pauses. What the
    /// notebook does next, like saving or undoing, then starts from all that was drawn.
    func reportPendingInk()
    /// Replaces the ink of a page with what an undone or redone step left there, in page points.
    func setInk(_ strokes: [PKStroke], for pageID: Page.ID)
    func scroll(to pageID: Page.ID, animated: Bool)
    /// Scrolls to the page unless part of it is already in view.
    func reveal(_ pageID: Page.ID)
    /// What the canvas shows, for a diagnostics report.
    func diagnosticsSnapshot() -> CanvasSnapshot
}

/// Scrolls and zooms the pages of a notebook as one continuous vertical stack and takes the handwriting.
///
/// A single PencilKit canvas is the scroll view of the whole notebook, so scrolling, zooming and ink
/// rendering are PencilKit's own. The canvas draws in document points. The page backgrounds lie beneath
/// its ink and follow its zoom.
///
/// Only the pages near the viewport have a view, and only they have their ink in the canvas: what
/// PencilKit holds, renders and analyses follows the screen and not the length of the notebook.
final class PagedCanvasView: UIView {
    weak var delegate: (any PagedCanvasDelegate)? {
        didSet { canvas.notebookUndoManager = delegate?.undoManager }
    }

    /// Called when the pencil or a finger starts to draw, erase or select.
    var onToolBegin: (() -> Void)?
    /// Called when a stroke of the eraser ends.
    var onEraseEnd: (() -> Void)?
    /// Called when a passage was circled to have it explained.
    var onCircle: ((CircledPassage) -> Void)?
    /// Called with what the user set a double tap on Apple Pencil to do.
    var onPencilShortcut: ((PencilShortcut) -> Void)?

    var tools = ToolSettings() {
        didSet {
            guard tools != oldValue else { return }
            applyTool()
            // A selection that the lasso leaves behind is put down when the tool changes.
            if oldValue.tool == .lasso, tools.tool != .lasso {
                reportedInk = nil
            }
            if oldValue.tool != tools.tool {
                circle.clear()
            }
            DiagnosticsLog.shared?.record("tools", tools)
        }
    }

    private enum ZoomLimit {
        static let minimumRelativeToFit: CGFloat = 0.5
        static let maximumRelativeToFit: CGFloat = 5
        /// PencilKit magnifies its canvas no further.
        static let maximum: CGFloat = 10
    }

    /// How far around the viewport the canvas holds ink, in viewport heights.
    private enum InkReach {
        /// Pages this close have their ink loaded before they scroll into view.
        static let load: CGFloat = 1
        /// Pages farther away give their ink up. The distance to `load` keeps a page from loading
        /// and unloading while the view moves back and forth.
        static let keep: CGFloat = 2
        /// While the view scrolls, pages give their ink up this many at a time: taking ink out of
        /// the canvas costs as much for one page as for several.
        static let pagesReleasedTogether = 4
    }

    /// How long the ink is left alone after a tool has lifted or the ink has changed, before the
    /// canvas reads it and replaces it. PencilKit finishes a stroke shortly after the tool has lifted,
    /// and the stroke must find the ink it was drawn on. Reading the ink takes time with every stroke
    /// the canvas holds, so it waits for a pause in the writing as well.
    private static let inkSettlingTime = Duration.milliseconds(120)

    /// Room below the last page, so that its end can be scrolled clear of a tool bar docked at the bottom.
    private static let bottomClearance: CGFloat = 96

    /// Around light paper the desk is a little darker than the paper, and around dark paper as well.
    static let deskColor = UIColor { traits in
        traits.userInterfaceStyle == .dark ? .black : .secondarySystemBackground
    }

    /// Document points per page point. PencilKit draws no even line thinner than 0.5 of its points,
    /// so the canvas draws pages at twice their size to allow lines half as thin on the page.
    static let documentScale: CGFloat = 2

    private let canvas = InkCanvasView()
    /// Holds the page backgrounds beneath the ink, laid out in document points.
    private let pagesView = UIView()
    private let desk = DeskView()
    /// Shows the line around a passage for the AI, laid out in document points like the pages.
    private let circle = CircleView()
    private let eraserIndicator = EraserIndicator()
    private let shapeHandles = ShapeHandlesView()
    private let renderPool = BackgroundRenderPool()

    private var pages: [Page] = []
    private var pageIDs: [Page.ID] = []
    private var indexByPageID: [Page.ID: Int] = [:]
    private var layout = PageStackLayout(pageSizes: [], scale: documentScale)
    private var pageViews: [Page.ID: PageBackgroundView] = [:]
    private var reusablePageViews: [PageBackgroundView] = []
    private var viewportSize = CGSize.zero
    private var isZooming = false
    private var isApplyingLayout = false
    private var isReplacingInk = false
    /// The pages whose ink is in the canvas, with that ink as it was last reported.
    private var inkRecord = CanvasInk<Page.ID, PKStroke>()
    /// Pages whose stored ink has been asked for and has not arrived.
    private var inkRequests: Set<Page.ID> = []
    /// Stored ink that arrived while the canvas could not take it.
    private var arrivedInk: [Page.ID: [PKStroke]] = [:]
    /// Pages that were drawn on before their stored ink arrived.
    private var pagesDrawnOnEarly: Set<Page.ID> = []
    private var isToolInUse = false
    private var hasUnreportedInk = false
    /// The strokes of the canvas when the record last agreed with all of them: how many there were
    /// and which was the last. Strokes drawn since lie on top of these and are told apart by that,
    /// without a look at the rest of the ink. `nil` when more than drawing may have changed the ink.
    private var reportedInk: (count: Int, lastID: UUID?)? = (0, nil)
    /// Runs while the ink settles after a tool was used or the ink has changed.
    private var inkSettling: Task<Void, Never>?
    private var hasErased = false
    private var observers: [any NSObjectProtocol] = []
    /// How the paper looks and in which appearance PencilKit draws, for as long as any page can be dark.
    private var paperAppearance = PaperAppearance.light
    /// The pages that stay light where paper is dark.
    private var lightPages: Set<Page.ID> = []
    /// Whether the pen's colour is the one for light pages beside dark ones.
    private var isToolSetForLightPage = false
    private var currentPageIndex: Int?
    private var pendingScrollTarget: Page.ID?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Self.deskColor

        canvas.delegate = self
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.alwaysBounceVertical = true
        // The canvas follows the paper, not the app: ink on light pages keeps its light-mode colours.
        canvas.overrideUserInterfaceStyle = .light
        canvas.onTouch = { [weak self] point in self?.prepareTool(for: point) }
        addSubview(canvas)

        for view in [pagesView, desk, circle] {
            view.layer.anchorPoint = .zero
            view.isUserInteractionEnabled = false
        }
        canvas.insertSubview(pagesView, at: 0)
        canvas.addSubview(circle)
        canvas.addSubview(desk)
        canvas.addInteraction(UIPencilInteraction(delegate: self))
        canvas.addGestureRecognizer(undoTap)
        canvas.addGestureRecognizer(eraserGesture)
        canvas.addGestureRecognizer(circleGesture)
        canvas.addGestureRecognizer(penHold)
        canvas.addGestureRecognizer(shapeTap)
        addSubview(eraserIndicator)
        shapeHandles.frame = bounds
        addSubview(shapeHandles)
        canvas.addGestureRecognizer(shapeDragGesture)

        updateAppearance()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.updateAppearance() }
        applyTool()
        applyInput()
        observe(UIResponder.keyboardWillShowNotification) { $0.keepKeyboardAway() }
        observe(UIApplication.willEnterForegroundNotification) { $0.updateAppearance() }
    }

    private func observe(_ name: Notification.Name, _ action: @escaping @MainActor (PagedCanvasView) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { action(self) }
            }
        })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    isolated deinit {
        inkSettling?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    // MARK: Appearance

    /// Shows the desk and the paper in the app's appearance.
    ///
    /// Where the app is dark, paper is dark and PencilKit draws ink in lighter colours that stand out
    /// from it; the strokes themselves keep their colours. Pages of a PDF with colours stay light. The canvas draws
    /// all its ink in one appearance, so on dark paper's canvas the ink of light pages is held in the
    /// colours that PencilKit turns into its own. Where all pages stay light, so does the canvas.
    ///
    /// The system switches the appearance back and forth to take pictures of an app in the background.
    /// The canvas waits until the app returns.
    private func updateAppearance() {
        guard UIApplication.shared.applicationState != .background else { return }
        desk.deskColor = Self.deskColor.resolvedColor(with: traitCollection)
        let appearance: PaperAppearance = lightPages.count < pages.count && traitCollection.userInterfaceStyle == .dark ? .dark : .light
        // What cannot be done under a tool is done once its ink has settled.
        guard appearance != paperAppearance, canReplaceInk else { return }
        if hasUnreportedInk {
            reportInkChanges()
        }
        deselectShape()
        paperAppearance = appearance
        canvas.overrideUserInterfaceStyle = appearance.interfaceStyle

        let strokes = canvas.drawing.strokes
        if strokes.contains(where: isOnLightPage) {
            let recolored = strokes.map { isOnLightPage($0) ? $0.withColorForOtherAppearance : $0 }
            replaceInk(with: recolored)
            let ink = DocumentInk.pageInk(in: recolored, layout: layout)
            for pageID in inkRecord.pageIDs {
                inkRecord.set(indexByPageID[pageID].flatMap { ink[$0] } ?? [], for: pageID)
            }
            reportedInk = (recolored.count, recolored.last?.id)
        }
        applyTool()
        for pageID in Array(pageViews.keys) {
            endDisplaying(pageID)
        }
        refresh()
    }

    private func staysLight(pageAt index: Int) -> Bool {
        lightPages.contains(pages[index].id)
    }

    private func isOnLightPage(_ stroke: PKStroke) -> Bool {
        DocumentInk.pageIndex(of: stroke, layout: layout).map(staysLight) ?? false
    }

    /// Whether the canvas holds the ink of a page in other colours than the notebook.
    private func convertsInk(ofPageAt index: Int) -> Bool {
        paperAppearance == .dark && staysLight(pageAt: index)
    }

    /// Turns the ink of a page from the colours of the notebook into those of the canvas or back.
    private func converted(_ strokes: [PKStroke], ofPageAt index: Int) -> [PKStroke] {
        convertsInk(ofPageAt: index) ? strokes.map(\.withColorForOtherAppearance) : strokes
    }

    /// Gives strokes that came from dark paper onto a light page, or the other way round, the colours of the
    /// page they are on now. The pen's colours tell which page a stroke was drawn on.
    ///
    /// - Returns: The strokes, or `nil` when all of them have the right colours.
    private func strokesInColorsOfTheirPages(_ strokes: [PKStroke]) -> [PKStroke]? {
        guard paperAppearance == .dark else { return nil }
        var isChanged = false
        let colored = strokes.map { stroke in
            guard let isConverted = stroke.ink.isConvertedPenColor, isConverted != isOnLightPage(stroke) else { return stroke }
            isChanged = true
            return stroke.withColorForOtherAppearance
        }
        return isChanged ? colored : nil
    }

    /// The pen draws in the colour that is right for the page it is about to touch.
    private func prepareTool(for point: CGPoint) {
        guard paperAppearance == .dark, !isToolInUse, tools.tool == .pen,
              let index = layout.pageIndex(nearestTo: canvas.convert(point, to: pagesView).y),
              staysLight(pageAt: index) != isToolSetForLightPage
        else { return }
        isToolSetForLightPage.toggle()
        setPencilKitTool()
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != viewportSize, bounds.width > 0, bounds.height > 0 else { return }

        let isFirstLayout = viewportSize == .zero
        let position = isFirstLayout ? nil : readingPosition()
        let zoomRelativeToFit = isFirstLayout ? 1 : canvas.zoomScale / fitZoom
        viewportSize = bounds.size
        canvas.frame = bounds

        applyLayout(zoom: fitZoom * zoomRelativeToFit)
        if let target = pendingScrollTarget {
            pendingScrollTarget = nil
            scroll(to: target, animated: false)
        } else if let position {
            restore(position)
        }
        settle()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        updateContentInset()
    }

    private var fitZoom: CGFloat { layout.zoom(fittingWidth: viewportSize.width) }

    private var pixelsPerPoint: CGFloat { canvas.zoomScale * traitCollection.displayScale }

    /// The viewport in document points.
    private var visibleRect: CGRect {
        let zoom = canvas.zoomScale
        return CGRect(
            x: canvas.contentOffset.x / zoom,
            y: canvas.contentOffset.y / zoom,
            width: viewportSize.width / zoom,
            height: viewportSize.height / zoom
        )
    }

    /// Sizes the content for the current page stack and re-applies the zoom, clamped to the limits
    /// that follow from the stack's width.
    private func applyLayout(zoom: CGFloat) {
        isApplyingLayout = true
        defer { isApplyingLayout = false }

        let fit = fitZoom
        let minimum = fit * ZoomLimit.minimumRelativeToFit
        let maximum = min(fit * ZoomLimit.maximumRelativeToFit, ZoomLimit.maximum)
        // The limits are widened first: a zoom outside the current limits would be clamped to them.
        canvas.minimumZoomScale = min(canvas.minimumZoomScale, minimum)
        canvas.maximumZoomScale = max(canvas.maximumZoomScale, maximum)
        canvas.zoomScale = min(max(zoom, minimum), maximum)
        canvas.minimumZoomScale = minimum
        canvas.maximumZoomScale = maximum
        canvas.contentSize = CGSize(
            width: layout.contentSize.width * canvas.zoomScale,
            height: layout.contentSize.height * canvas.zoomScale
        )
        pagesView.bounds = CGRect(origin: .zero, size: layout.contentSize)
        desk.bounds = pagesView.bounds
        circle.bounds = pagesView.bounds
        applyZoomToPages()
        updateContentInset()
    }

    /// The canvas magnifies its ink itself; the views that share its document coordinates follow here.
    ///
    /// A zoom that went beyond its limit springs back once the fingers lift. The canvas then takes
    /// its final zoom at once and animates the view it magnifies there. Where UIKit does that inside
    /// an animation block, the pages and the desk are animated along with it; where it does not, they
    /// are given its animation. Otherwise they would show at the final zoom while the ink is still
    /// on its way.
    private func applyZoomToPages() {
        let scale = CGAffineTransform(scaleX: canvas.zoomScale, y: canvas.zoomScale)
        let springBack = zoomAnimation
        for view in [pagesView, desk, circle] {
            view.layer.position = .zero
            view.transform = scale
            if let springBack, view.layer.animation(forKey: "transform") == nil {
                view.layer.add(springBack, forKey: "transform")
            }
        }
    }

    /// The animation with which the canvas brings the content it magnifies to its zoom, while it runs.
    private var zoomAnimation: CAAnimation? {
        canvas.subviews.lazy
            .filter { $0 !== self.pagesView && $0 !== self.desk && $0 !== self.circle }
            .compactMap { $0.layer.animation(forKey: "transform") }
            .first
    }

    /// Centres content that is smaller than the viewport and keeps the last page clear of
    /// the home indicator and the tool bar.
    private func updateContentInset() {
        let scale = traitCollection.displayScale
        let content = canvas.contentSize
        let horizontal = PixelGrid.snap(max(0, (viewportSize.width - content.width) / 2), pixelsPerPoint: scale)
        let vertical = PixelGrid.snap(max(0, (viewportSize.height - content.height) / 2), pixelsPerPoint: scale)
        let bottom = max(vertical, safeAreaInsets.bottom + Self.bottomClearance)
        let inset = UIEdgeInsets(top: vertical, left: horizontal, bottom: bottom, right: horizontal)
        if canvas.contentInset != inset {
            canvas.contentInset = inset
            canvas.verticalScrollIndicatorInsets.bottom = safeAreaInsets.bottom
        }
    }

    /// Brings the page backgrounds to full sharpness for the zoom the view has come to rest at.
    private func settle() {
        for (pageID, view) in pageViews {
            guard let index = indexByPageID[pageID] else { continue }
            place(view, atPageAt: index)
        }
        refresh()
    }

    /// Updates which pages have views and what each of them shows, for the current scroll position and zoom.
    private func refresh() {
        guard viewportSize != .zero, !isApplyingLayout else { return }
        let visible = visibleRect
        updateDisplayedPages(around: visible)

        // During a pinch the backgrounds keep their resolution; only pages that show nothing yet are rendered.
        let pixelsPerPagePoint = pixelsPerPoint * layout.scale
        for (pageID, view) in pageViews where !isZooming || view.isBlank {
            guard let index = indexByPageID[pageID] else { continue }
            view.update(
                visibleRect: visible.applying(layout.transform(ofPageAt: index).inverted()),
                pixelsPerPoint: pixelsPerPagePoint
            )
        }
        showDesk(around: visible)
        showShapeHandles()
        reportCurrentPage(in: visible)
        requestInk(around: visible)
        releaseDistantInk(isScrolling: isScrolling)
    }

    // MARK: Page views

    /// Pages this close to the viewport get a view; pages farther away give it up. Both in viewport
    /// heights. The distance between the two keeps a page from coming and going while the view moves
    /// back and forth, and a page's background from being rendered again.
    private enum PageReach {
        static let show: CGFloat = 0.5
        static let keep: CGFloat = 1.5
    }

    private func updateDisplayedPages(around visible: CGRect) {
        // While a zoom springs back, the canvas already reports where it will end; until then, more
        // of the notebook is in view.
        if zoomAnimation == nil {
            let kept = Set(layout.pageIndices(intersecting: visible.insetBy(dx: 0, dy: -visible.height * PageReach.keep)).map { pages[$0].id })
            for pageID in pageViews.keys where !kept.contains(pageID) {
                endDisplaying(pageID)
            }
        }
        for index in layout.pageIndices(intersecting: visible.insetBy(dx: 0, dy: -visible.height * PageReach.show))
        where pageViews[pages[index].id] == nil {
            display(pageAt: index)
        }
    }

    private func display(pageAt index: Int) {
        guard let delegate else { return }
        let page = pages[index]
        let view = reusablePageViews.popLast() ?? PageBackgroundView(renderPool: renderPool)
        view.display(pageSize: page.size.cgSize, renderer: delegate.backgroundRenderer(for: page, appearance: paperAppearance))
        place(view, atPageAt: index)
        pagesView.addSubview(view)
        pageViews[page.id] = view
    }

    /// A page view keeps its bounds in page points and is magnified to its frame in the stack, with
    /// its corner on a screen pixel.
    private func place(_ view: PageBackgroundView, atPageAt index: Int) {
        let frame = layout.frame(ofPageAt: index)
        let origin = PixelGrid.snap(frame.origin, pixelsPerPoint: pixelsPerPoint)
        view.transform = CGAffineTransform(scaleX: layout.scale, y: layout.scale)
        view.center = CGPoint(x: origin.x + frame.width / 2, y: origin.y + frame.height / 2)
    }

    private func endDisplaying(_ pageID: Page.ID) {
        guard let view = pageViews.removeValue(forKey: pageID) else { return }
        view.removeFromSuperview()
        view.reset()
        reusablePageViews.append(view)
    }

    /// Covers what lies around the pages, a viewport further than can be seen: a zoom that springs
    /// back from beyond its limit comes to rest inside that.
    private func showDesk(around visible: CGRect) {
        let area = visible.insetBy(dx: -visible.width, dy: -visible.height)
        let shown = layout.pageIndices(intersecting: area).compactMap { pageViews[pages[$0].id]?.frame }
        desk.show(Desk.rects(around: shown, in: area))
    }

    private func reportCurrentPage(in visible: CGRect) {
        let index = layout.pageIndex(nearestTo: visible.midY)
        guard index != currentPageIndex else { return }
        currentPageIndex = index
        if let index {
            delegate?.canvasDidShowPage(at: index)
        }
    }

    // MARK: Reading position

    /// A place in the notebook that survives changes to the page stack, the zoom and the viewport.
    private struct ReadingPosition {
        let pageID: Page.ID
        /// From the top of the page to the top of the viewport, in document points.
        let offsetInPage: CGFloat
    }

    private func readingPosition() -> ReadingPosition? {
        let visible = visibleRect
        guard let index = layout.pageIndices(intersecting: visible).first ?? layout.pageIndex(nearestTo: visible.minY) else {
            return nil
        }
        return ReadingPosition(pageID: pages[index].id, offsetInPage: visible.minY - layout.frame(ofPageAt: index).minY)
    }

    private func restore(_ position: ReadingPosition) {
        var offset = canvas.contentOffset
        if let index = indexByPageID[position.pageID] {
            offset.y = (layout.frame(ofPageAt: index).minY + position.offsetInPage) * canvas.zoomScale
        }
        canvas.contentOffset = clamped(offset)
    }

    private func clamped(_ offset: CGPoint) -> CGPoint {
        let inset = canvas.contentInset
        let content = canvas.contentSize
        let maxX = max(-inset.left, content.width - viewportSize.width + inset.right)
        let maxY = max(-inset.top, content.height - viewportSize.height + inset.bottom)
        return CGPoint(x: min(max(offset.x, -inset.left), maxX), y: min(max(offset.y, -inset.top), maxY))
    }

    // MARK: Ink

    /// Replacing the ink under a tool would take the stroke away from it, and replacing it during
    /// a pinch would re-render what PencilKit is magnifying.
    private var canReplaceInk: Bool { !isToolInUse && inkSettling == nil && !isZooming }

    private func replaceInk(with strokes: [PKStroke]) {
        replaceInk(with: PKDrawing(strokes: strokes))
    }

    private func replaceInk(with drawing: PKDrawing) {
        isReplacingInk = true
        canvas.drawing = drawing
        isReplacingInk = false
        reportedInk = nil
        if tools.tool == .eraser {
            strokePoints.prepare(for: drawing.strokes)
        }
    }

    private func pageIDs(within reach: CGFloat, of visible: CGRect) -> [Page.ID] {
        layout.pageIndices(intersecting: visible.insetBy(dx: 0, dy: -visible.height * reach)).map { pageIDs[$0] }
    }

    private func holdsOrAwaitsInk(of pageID: Page.ID) -> Bool {
        inkRecord.contains(pageID) || inkRequests.contains(pageID) || arrivedInk[pageID] != nil
    }

    private func requestInk(around visible: CGRect) {
        for pageID in pageIDs(within: InkReach.load, of: visible) where !holdsOrAwaitsInk(of: pageID) {
            requestInk(of: pageID)
        }
    }

    private func requestInk(of pageID: Page.ID) {
        guard let delegate else { return }
        inkRequests.insert(pageID)
        Task { [weak self] in
            let strokes = await delegate.ink(for: pageID)
            self?.inkDidArrive(strokes, for: pageID)
        }
    }

    private func inkDidArrive(_ strokes: [PKStroke], for pageID: Page.ID) {
        // The request is gone when the page was removed in the meantime.
        guard inkRequests.remove(pageID) != nil, indexByPageID[pageID] != nil else { return }
        guard pageIDs(within: InkReach.keep, of: visibleRect).contains(pageID) else {
            delegate?.canvasDidEndDisplayingInk(of: pageID)
            return
        }
        arrivedInk[pageID] = strokes
        showArrivedInk()
    }

    /// Puts stored ink that has arrived into the canvas.
    ///
    /// The ink is added to what the canvas holds, which costs no more than the arriving ink itself.
    /// Only where a page was drawn on before its stored ink arrived is the ink of the canvas put
    /// together anew, with the stored ink beneath what was drawn.
    private func showArrivedInk() {
        guard canReplaceInk, !arrivedInk.isEmpty else { return }
        var arrived: [Int: [PKStroke]] = [:]
        var wasDrawnOn = false
        for (pageID, stored) in arrivedInk {
            guard let index = indexByPageID[pageID] else { continue }
            let ink = converted(stored, ofPageAt: index)
            arrived[index] = ink
            inkRecord.set(ink, for: pageID)
            wasDrawnOn = pagesDrawnOnEarly.remove(pageID) != nil || wasDrawnOn
        }
        arrivedInk.removeAll()

        if wasDrawnOn {
            var strokes = canvas.drawing.strokes
            for (index, ink) in arrived {
                strokes = DocumentInk.strokes(strokes, adding: ink, beneathPageAt: index, layout: layout)
            }
            replaceInk(with: strokes)
            reportInkChanges()
            return
        }

        let placed = DocumentInk.strokes(joining: arrived, layout: layout)
        guard !placed.isEmpty else { return }
        let reported = reportedInk
        var drawing = canvas.drawing
        drawing.append(PKDrawing(strokes: placed))
        replaceInk(with: drawing)
        // The record took the arriving ink above and agrees with the canvas as it did before.
        reportedInk = reported.map { (count: $0.count + placed.count, lastID: placed.last?.id) }
    }

    private var isScrolling: Bool { canvas.isDragging || canvas.isDecelerating }

    /// Takes the ink of pages far from the viewport out of the canvas. It stays with the notebook.
    ///
    /// - Parameter isScrolling: While the view scrolls, pages wait until several of them can give
    ///   their ink up together.
    private func releaseDistantInk(isScrolling: Bool) {
        guard canReplaceInk, viewportSize != .zero else { return }
        let kept = Set(pageIDs(within: InkReach.keep, of: visibleRect))
        let leaving = inkRecord.pageIDs.subtracting(kept)
        guard !leaving.isEmpty, !isScrolling || leaving.count >= InkReach.pagesReleasedTogether else { return }

        // Ink that leaves the canvas unreported would be lost.
        if hasUnreportedInk {
            reportInkChanges()
        }
        let agrees = reportedInk != nil
        let strokes = canvas.drawing.strokes
        let remaining = DocumentInk.strokes(strokes, removingPagesAt: Set(leaving.compactMap { indexByPageID[$0] }), layout: layout)
        if remaining.count != strokes.count {
            replaceInk(with: remaining)
            reportedInk = agrees ? (remaining.count, remaining.last?.id) : nil
        }
        for pageID in leaving {
            inkRecord.remove(pageID)
            delegate?.canvasDidEndDisplayingInk(of: pageID)
        }
    }

    /// Waits for the ink to settle, then brings the canvas and the notebook up to date.
    private func settleInk() {
        inkSettling?.cancel()
        inkSettling = Task { [weak self] in
            try? await Task.sleep(for: Self.inkSettlingTime)
            guard !Task.isCancelled, let self else { return }
            self.inkSettling = nil
            self.inkDidSettle()
        }
    }

    private func inkDidSettle() {
        guard !isToolInUse else { return }
        if hasUnreportedInk {
            reportInkChanges()
        }
        updateAppearance()
        showArrivedInk()
        releaseDistantInk(isScrolling: isScrolling)
        if let editedShape, !canvas.drawing.strokes.contains(where: { $0.id == editedShape.strokeID }) {
            deselectShape()
        }
        if hasErased {
            hasErased = false
            onEraseEnd?()
        }
    }

    /// The strokes that were drawn on top of the ink the record agrees with, or `nil` when more than
    /// that may have changed.
    private func strokesDrawn(onTopOfReportedInkIn strokes: [PKStroke]) -> [PKStroke]? {
        guard let reportedInk, strokes.count >= reportedInk.count else { return nil }
        if reportedInk.count > 0, strokes[reportedInk.count - 1].id != reportedInk.lastID { return nil }
        return Array(strokes[reportedInk.count...])
    }

    /// Splits what was drawn across the edge of a page into one stroke on each page and tells the
    /// notebook which pages' ink differs from what it was told last.
    ///
    /// After plain drawing, that takes a look at the new strokes only, and each of them, with all
    /// its parts, is a step of its own to undo; a stroke that scribbles over ink then takes it away
    /// in a step of its own. After anything else, all the ink of the canvas is compared with the record.
    private func reportInkChanges() {
        hasUnreportedInk = false
        var strokes = canvas.drawing.strokes
        if let drawn = strokesDrawn(onTopOfReportedInkIn: strokes) {
            guard !drawn.isEmpty else { return }
            if let log = DiagnosticsLog.shared {
                for stroke in drawn {
                    log.record("stroke", StrokeRecord(stroke, zoom: canvas.zoomScale))
                }
            }
            let steps = drawn.map { stroke in
                let parts = DocumentInk.strokesSplitAtPages([stroke], layout: layout) ?? [stroke]
                return strokesInColorsOfTheirPages(parts) ?? parts
            }
            let parts = steps.flatMap { $0 }
            if parts.map(\.id) != drawn.map(\.id) {
                strokes.replaceSubrange((strokes.count - drawn.count)..., with: parts)
                replaceInk(with: strokes)
            }
            for step in steps where !step.isEmpty {
                tellNotebook(inkRecord.add(step, layout: layout, pageIDs: pageIDs))
            }
            reportedInk = (strokes.count, strokes.last?.id)
            for (stroke, step) in zip(drawn, steps) where !step.isEmpty {
                eraseScribbled(by: stroke, drawnAs: step)
            }
            return
        }
        let split = DocumentInk.strokesSplitAtPages(strokes, layout: layout)
        if let changed = strokesInColorsOfTheirPages(split ?? strokes) ?? split {
            strokes = changed
            replaceInk(with: changed)
        }
        let comparison = inkRecord.compare(with: strokes, layout: layout, pageIDs: pageIDs)
        DiagnosticsLog.shared?.record("inkCompared", InkComparisonRecord(
            tool: tools.tool, strokes: strokes.count, changedPages: comparison.changes.map(\.pageID)
        ))
        tellNotebook(comparison)
        reportedInk = (strokes.count, strokes.last?.id)
    }

    private func tellNotebook(_ comparison: CanvasInk<Page.ID, PKStroke>.Comparison) {
        // A stroke can land on a page before its stored ink has. It is reported once both are there.
        pagesDrawnOnEarly.formUnion(comparison.pagesMissingInk)
        for pageID in comparison.pagesMissingInk where !holdsOrAwaitsInk(of: pageID) {
            requestInk(of: pageID)
        }
        if !comparison.changes.isEmpty {
            delegate?.canvasDidChangeInk(comparison.changes.map { change in
                guard let index = indexByPageID[change.pageID], convertsInk(ofPageAt: index) else { return change }
                return PageInkChange(
                    pageID: change.pageID, before: converted(change.before, ofPageAt: index), after: converted(change.after, ofPageAt: index)
                )
            })
        }
    }

    /// Carries the ink along with its pages after the page stack changed.
    private func moveInk(from oldPageIDs: [Page.ID], in oldLayout: PageStackLayout) {
        var newIndices: [Int: Int] = [:]
        var keepsItsPlace = true
        for (oldIndex, pageID) in oldPageIDs.enumerated() {
            if let newIndex = indexByPageID[pageID] {
                newIndices[oldIndex] = newIndex
                keepsItsPlace = keepsItsPlace && layout.frame(ofPageAt: newIndex).origin == oldLayout.frame(ofPageAt: oldIndex).origin
            } else {
                inkRecord.remove(pageID)
                inkRequests.remove(pageID)
                arrivedInk[pageID] = nil
                pagesDrawnOnEarly.remove(pageID)
                keepsItsPlace = false
            }
        }
        let strokes = canvas.drawing.strokes
        guard !keepsItsPlace, !strokes.isEmpty else { return }
        replaceInk(with: DocumentInk.strokes(strokes, movedFrom: oldLayout, to: layout, newIndices: newIndices))
    }

    // MARK: Input

    /// Only Apple Pencil writes; fingers scroll and zoom. The Simulator has no Apple Pencil, so a
    /// finger or the pointer stands in for it there.
    private func applyInput() {
        #if targetEnvironment(simulator)
        canvas.drawingPolicy = .anyInput
        let writing = [UITouch.TouchType.pencil, .direct]
        #else
        canvas.drawingPolicy = .pencilOnly
        let writing = [UITouch.TouchType.pencil]
        #endif
        for gesture in [eraserGesture, circleGesture, penHold] {
            gesture.allowedTouchTypes = writing.map { NSNumber(value: $0.rawValue) }
        }
        shapeTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
    }

    private func applyTool() {
        setPencilKitTool()
        let isErasing = tools.tool == .eraser
        canvas.drawingGestureRecognizer.isEnabled = tools.tool.isPencilKitTool
        eraserGesture.isEnabled = isErasing
        circleGesture.isEnabled = tools.tool == .explain
        penHold.isEnabled = tools.tool == .pen
        shapeTap.isEnabled = tools.tool == .pen
        deselectShape()
        if isErasing {
            strokePoints.prepare(for: canvas.drawing.strokes)
        }
        applySelectionGestures()
        eraserIndicator.hide()
    }

    private func setPencilKitTool() {
        let color = paperAppearance == .dark && isToolSetForLightPage ? tools.penColor.uiColor.forOtherAppearance : nil
        if let tool = tools.pencilKitTool(documentScale: Self.documentScale, color: color) {
            canvas.tool = tool
        }
    }

    // MARK: Shapes

    private enum ShapeMetrics {
        /// A line shorter than this on the screen is writing, not a shape.
        static let shortestLength: CGFloat = 40
        /// How far apart the points lie that a shape's line is made of, in document points.
        static let pointSpacing: CGFloat = 4
        /// A tap this close to a shape's line on the screen takes hold of the shape.
        static let tapReach: CGFloat = 14
        /// A corner or an end this close to another shape on the screen clings to it.
        static let snapReach: CGFloat = 10
        /// What is smaller than this on the screen is the tremble of the hand in a held line.
        static let finestDetail: CGFloat = 5
    }

    /// A shape in the canvas that is being changed, and the stroke that draws it now.
    private struct ShapeInHand {
        var shape: RecognizedShape
        var strokeID: UUID
        let ink: PKInk
        let pointSize: CGFloat
    }

    /// A line that is no shape and was smoothed where it lies, and the stroke that draws it now.
    private struct LineInHand {
        /// The line as the pen drew it, without its rest.
        var points: [CGPoint]
        var strokeID: UUID
        let ink: PKInk
        let pointSize: CGFloat
    }

    /// The shape under the pen that made it, as it snapped. The pen pulls at it until it lifts.
    private var heldShape: ShapeInHand?
    /// The smoothed line under the pen that drew it. The pen draws on at its end until it lifts.
    private var heldLine: LineInHand?
    /// The shape that was tapped and shows its handles.
    private var editedShape: ShapeInHand?
    private var strokeCountAtToolBegin = 0
    private var isChangingShape = false
    /// What the shape in hand clings to, for as long as it is in hand.
    private var shapeSnap: ShapeSnap?

    /// What a shape clings to while it is drawn or changed: the shapes in sight, but for itself.
    private func snap(for strokeID: UUID?) -> ShapeSnap {
        if let shapeSnap { return shapeSnap }
        let inSight = canvas.convert(canvas.bounds, to: pagesView)
        let shapes = canvas.drawing.strokes
            .filter { $0.id != strokeID && $0.renderBounds.intersects(inSight) }
            .compactMap(\.shape)
        let snap = ShapeSnap(shapes: shapes, reach: ShapeMetrics.snapReach / canvas.zoomScale)
        shapeSnap = snap
        return snap
    }
    /// Where a shape was tapped, in document points. In the Simulator, where a finger draws, the tap
    /// leaves a dot in the ink there, at once or a moment later, which is taken out again.
    private var tapWithDot: CGPoint?

    private lazy var penHold = PenHoldGestureRecognizer(
        coordinates: pagesView,
        onHold: { [weak self] line in self?.cleanHeldLine(line) ?? false },
        onPull: { [weak self] grip, way in self?.pullHeldLine(from: grip, along: way) },
        onRelease: { [weak self] in self?.releaseHeldLine() }
    )

    private lazy var shapeTap: UITapGestureRecognizer = {
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapShape(_:)))
        tap.delegate = self
        return tap
    }()

    /// Replaces the line that the pen is drawing with the shape it comes closest to or, if it is
    /// close to none, with the same line smoothed. The pen's stroke ends there, and what replaces it
    /// is a stroke as if the pen had drawn it. Until `releaseHeldLine()`, the pen that drew it can
    /// pull at the shape or draw on at the end of the line.
    ///
    /// - Parameter line: The line so far, in document points.
    /// - Returns: Whether the line was replaced. One that is short or scribbles stays with the pen.
    func cleanHeldLine(_ line: [CGPoint]) -> Bool {
        let length = zip(line, line.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
        guard isToolInUse, shapeDrag == nil, length * canvas.zoomScale >= ShapeMetrics.shortestLength,
              let pen = canvas.tool as? PKInkingTool
        else { return false }
        let recognized = ShapeRecognizer.shape(for: line)
        let isScribble = recognized == nil
            && Scribble(line, stretch: ScribbleMetrics.stretch / canvas.zoomScale, width: pen.width) != nil
        DiagnosticsLog.shared?.record("penHold", PenHoldRecord(
            length: Rounded(length), zoom: Rounded(canvas.zoomScale, places: 3),
            shape: recognized.map { String(describing: $0) }, isSmoothed: recognized == nil && !isScribble,
            points: line.map(\.diagnostics)
        ))
        guard !isScribble else { return false }

        // A stroke whose gesture is switched off ends without leaving a trace in the ink.
        canvas.drawingGestureRecognizer.isEnabled = false
        canvas.drawingGestureRecognizer.isEnabled = true
        // The line is still in the pen's hand.
        isToolInUse = true
        inkSettling?.cancel()
        inkSettling = nil

        let pointSize = pen.width + 2
        let stroke: PKStroke
        if let recognized {
            shapeSnap = nil
            let shape = snap(for: nil).snapped(recognized)
            stroke = PKStroke(shape, ink: pen.ink, pointSize: pointSize, pointSpacing: ShapeMetrics.pointSpacing)
            heldShape = ShapeInHand(shape: shape, strokeID: stroke.id, ink: pen.ink, pointSize: pointSize)
        } else {
            stroke = smoothStroke(along: line, ink: pen.ink, pointSize: pointSize)
            // The pen's rest is no part of the line if the pen draws on from here.
            let points = LineSmoother.settled(line, detail: ShapeMetrics.finestDetail / canvas.zoomScale)
            heldLine = LineInHand(points: points, strokeID: stroke.id, ink: pen.ink, pointSize: pointSize)
        }
        var drawing = canvas.drawing
        drawing.strokes.append(stroke)
        canvas.drawing = drawing
        if let end = line.last {
            UICanvasFeedbackGenerator(view: canvas).alignmentOccurred(at: pagesView.convert(end, to: canvas))
        }
        return true
    }

    /// Turns and scales the shape the pen holds, so that what was under the pen at `grip` follows
    /// it to the end of `way`, or draws the smoothed line it holds on along `way`. Both in document points.
    func pullHeldLine(from grip: CGPoint, along way: [CGPoint]) {
        guard let pen = way.last else { return }
        if let held = heldShape {
            var pulled = held
            pulled.shape = snap(for: held.strokeID).snapped(held.shape.pulled(from: grip, to: pen))
            // The shape as it snapped stays the one that is pulled at.
            heldShape?.strokeID = draw(pulled) ?? held.strokeID
        } else if var held = heldLine {
            held.points += way
            let stroke = smoothStroke(along: held.points, ink: held.ink, pointSize: held.pointSize)
            held.strokeID = replaceStroke(held.strokeID, with: stroke) ?? held.strokeID
            heldLine = held
        }
    }

    /// The pen that held a shape or a smoothed line has lifted.
    func releaseHeldLine() {
        guard heldShape != nil || heldLine != nil else { return }
        heldShape = nil
        heldLine = nil
        shapeSnap = nil
        isToolInUse = false
        settleInk()
    }

    private func smoothStroke(along line: [CGPoint], ink: PKInk, pointSize: CGFloat) -> PKStroke {
        let points = LineSmoother.splineControlPoints(
            for: line, detail: ShapeMetrics.finestDetail / canvas.zoomScale, spacing: ShapeMetrics.pointSpacing
        )
        return PKStroke(splineControlPoints: points, ink: ink, pointSize: pointSize)
    }

    /// Draws a shape in place of the stroke that drew it before.
    ///
    /// - Returns: The identifier of the new stroke, or `nil` when the old one is gone.
    private func draw(_ shape: ShapeInHand) -> UUID? {
        let stroke = PKStroke(shape.shape, ink: shape.ink, pointSize: shape.pointSize, pointSpacing: ShapeMetrics.pointSpacing)
        return replaceStroke(shape.strokeID, with: stroke)
    }

    /// - Returns: The identifier of the new stroke, or `nil` when the old one is gone.
    private func replaceStroke(_ strokeID: UUID, with stroke: PKStroke) -> UUID? {
        var drawing = canvas.drawing
        guard let index = drawing.strokes.lastIndex(where: { $0.id == strokeID }) else { return nil }
        drawing.strokes[index] = stroke
        isChangingShape = true
        canvas.drawing = drawing
        isChangingShape = false
        return stroke.id
    }

    /// A tap of a finger on the line of a shape shows the shape's handles; a tap elsewhere puts
    /// them away.
    @objc private func tapShape(_ tap: UITapGestureRecognizer) {
        if !selectShape(at: tap.location(in: pagesView)) {
            deselectShape()
        }
    }

    /// Shows the handles of the topmost shape whose line passes `point`, in document points.
    ///
    /// - Returns: Whether there is such a shape.
    @discardableResult
    func selectShape(at point: CGPoint) -> Bool {
        let reach = ShapeMetrics.tapReach / canvas.zoomScale
        let hit = canvas.drawing.strokes.reversed().lazy
            .filter { $0.renderBounds.insetBy(dx: -reach, dy: -reach).contains(point) }
            .compactMap { stroke in stroke.shape.map { (stroke, $0) } }
            .first { $0.1.distance(to: point) <= reach + $0.0.pointSizeInDrawing }
        guard let (stroke, shape) = hit else { return false }

        #if targetEnvironment(simulator)
        // The tap's own stroke ends here if it has not yet, and is taken out if it has.
        canvas.drawingGestureRecognizer.isEnabled = false
        canvas.drawingGestureRecognizer.isEnabled = true
        tapWithDot = point
        discardTapDot()
        #endif
        editedShape = ShapeInHand(shape: shape, strokeID: stroke.id, ink: stroke.ink, pointSize: stroke.pointSizeInDrawing)
        showShapeHandles()
        return true
    }

    /// - Returns: Whether the ink's last stroke was the dot of a tap on a shape and is gone.
    @discardableResult
    private func discardTapDot() -> Bool {
        guard let tap = tapWithDot else { return false }
        let strokes = canvas.drawing.strokes
        let reach = ShapeMetrics.tapReach / canvas.zoomScale
        guard strokes.count == strokeCountAtToolBegin + 1, let dot = strokes.last?.renderBounds,
              max(dot.width, dot.height) <= 2 * reach, dot.insetBy(dx: -reach, dy: -reach).contains(tap)
        else { return false }
        tapWithDot = nil
        let agrees = reportedInk
        replaceInk(with: Array(strokes.dropLast()))
        reportedInk = agrees
        return true
    }

    private func deselectShape() {
        tapWithDot = nil
        guard editedShape != nil else { return }
        editedShape = nil
        shapeSnap = nil
        shapeHandles.show([])
    }

    /// Places the handles on the shape that was tapped, where it is on the screen now.
    private func showShapeHandles() {
        guard let editedShape else { return }
        shapeHandles.show(editedShape.shape.handles.map { pagesView.convert($0, to: shapeHandles) })
    }

    /// What a finger that drags the tapped shape has hold of.
    private enum ShapeDrag {
        /// A knob, with how far its middle is from the finger.
        case knob(index: Int, offset: CGPoint)
        /// The line of the shape, with the shape as it was when the drag began.
        case line(RecognizedShape)
    }

    private var shapeDrag: ShapeDrag?

    /// A finger or the pen on a knob of the tapped shape changes the shape, and a finger on its line
    /// moves it. The gesture takes the touch as it lands there, before the canvas scrolls with it
    /// or the pen writes.
    private lazy var shapeDragGesture: SingleTouchGestureRecognizer = {
        let drag = SingleTouchGestureRecognizer(target: self, action: #selector(dragShape(_:)))
        drag.allowedTouchTypes = [UITouch.TouchType.direct, .pencil].map { NSNumber(value: $0.rawValue) }
        drag.delegate = self
        return drag
    }()

    /// Where the finger that drags the tapped shape landed, in the handles' view.
    private var shapeDragStart = CGPoint.zero

    private func isOnTappedShape(_ place: CGPoint) -> Bool {
        guard let editedShape else { return false }
        let reach = ShapeMetrics.tapReach / canvas.zoomScale
        return shapeHandles.knob(near: place) != nil
            || editedShape.shape.distance(to: shapeHandles.convert(place, to: pagesView)) <= reach
    }

    @objc private func dragShape(_ gesture: SingleTouchGestureRecognizer) {
        let location = gesture.location(in: shapeHandles)
        switch gesture.state {
        case .began:
            guard let editedShape else { return }
            shapeSnap = nil
            shapeDragStart = location
            if let knob = shapeHandles.knob(near: location) {
                shapeDrag = .knob(index: knob.index, offset: CGPoint(x: knob.center.x - location.x, y: knob.center.y - location.y))
            } else {
                shapeDrag = .line(editedShape.shape)
            }
            // What was drawn before is a step of its own.
            reportPendingInk()
            isToolInUse = true
            inkSettling?.cancel()
            inkSettling = nil
        case .changed:
            switch shapeDrag {
            case .knob(let index, let offset):
                let place = CGPoint(x: location.x + offset.x, y: location.y + offset.y)
                moveShapeHandle(at: index, to: shapeHandles.convert(place, to: pagesView))
            case .line(let shape):
                let zoom = canvas.zoomScale
                moveShape(shape, by: CGVector(dx: (location.x - shapeDragStart.x) / zoom, dy: (location.y - shapeDragStart.y) / zoom))
            case nil:
                break
            }
        default:
            canvas.drawingGestureRecognizer.isEnabled = tools.tool.isPencilKitTool
            guard shapeDrag != nil else { return }
            shapeDrag = nil
            shapeSnap = nil
            isToolInUse = false
            settleInk()
        }
    }

    /// Moves a handle of the tapped shape to `point`, in document points.
    func moveShapeHandle(at index: Int, to point: CGPoint) {
        guard let edited = editedShape else { return }
        change(edited, to: snap(for: edited.strokeID).movingHandle(of: edited.shape, at: index, to: point))
    }

    /// Puts the tapped shape where `shape`, as it was when a finger began to move it, comes to lie
    /// when moved by `offset` in document points.
    func moveShape(_ shape: RecognizedShape, by offset: CGVector) {
        guard let edited = editedShape else { return }
        change(edited, to: shape.moved(by: offset))
    }

    private func change(_ edited: ShapeInHand, to shape: RecognizedShape) {
        var edited = edited
        edited.shape = shape
        guard let strokeID = draw(edited) else {
            deselectShape()
            return
        }
        edited.strokeID = strokeID
        editedShape = edited
        // The shape changed where it lies in the ink, beneath what was drawn after it.
        reportedInk = nil
        showShapeHandles()
    }

    // MARK: Erasing

    /// The eraser cuts what it touches out of the strokes, across their whole width, where PencilKit's
    /// erasers would take whole strokes or leave slivers of a line beside the eraser's path.
    private lazy var eraserGesture: SingleTouchGestureRecognizer = {
        let gesture = SingleTouchGestureRecognizer(target: self, action: #selector(followEraser(_:)))
        gesture.delegate = self
        return gesture
    }()

    /// Where the eraser was when it last erased, in document points.
    private var lastEraserLocation: CGPoint?
    /// Where the eraser has passed and how many strokes there were before, for a diagnostics report.
    private var eraserTrace: (points: [CGPoint], strokesBefore: Int)?
    /// The ink while the eraser is down. Nothing else changes the canvas's ink while a tool is in use.
    private var inkEraser: InkEraser?
    private let strokePoints = StrokePoints()

    @objc private func followEraser(_ gesture: SingleTouchGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            if gesture.state == .began {
                isToolInUse = true
                inkSettling?.cancel()
                inkSettling = nil
                hasErased = true
                deselectShape()
                inkEraser = InkEraser(strokes: canvas.drawing.strokes, points: strokePoints)
                if DiagnosticsLog.shared != nil {
                    eraserTrace = ([], canvas.drawing.strokes.count)
                }
                onToolBegin?()
            }
            eraserIndicator.show(at: gesture.location(in: self), diameter: tools.eraserDiameter)
            let location = gesture.location(in: pagesView)
            eraserTrace?.points.append(location)
            erase(from: lastEraserLocation ?? location, to: location)
            lastEraserLocation = location
        default:
            if let trace = eraserTrace {
                DiagnosticsLog.shared?.record("eraser", EraserRecord(
                    diameter: Rounded(tools.eraserDiameter), zoom: Rounded(canvas.zoomScale, places: 3),
                    points: trace.points.map(\.diagnostics), strokesBefore: trace.strokesBefore, strokesAfter: canvas.drawing.strokes.count
                ))
                eraserTrace = nil
            }
            eraserIndicator.hide()
            lastEraserLocation = nil
            inkEraser = nil
            strokePoints.prepare(for: canvas.drawing.strokes)
            isToolInUse = false
            settleInk()
        }
    }

    /// Erases what the eraser swept over between two places in document points.
    private func erase(from start: CGPoint, to end: CGPoint) {
        let radius = tools.eraserDiameter / 2 / canvas.zoomScale
        guard inkEraser?.erase(from: start, to: end, radius: radius) == true, let strokes = inkEraser?.strokes else { return }
        reportedInk = nil
        canvas.drawing = PKDrawing(strokes: strokes)
    }

    // MARK: Circling

    /// The width of the line around a passage, in screen points.
    private static let circleWidth: CGFloat = 3

    private lazy var circleGesture: SingleTouchGestureRecognizer = {
        let gesture = SingleTouchGestureRecognizer(target: self, action: #selector(followCircle(_:)))
        gesture.delegate = self
        return gesture
    }()

    @objc private func followCircle(_ gesture: SingleTouchGestureRecognizer) {
        let location = gesture.location(in: pagesView)
        switch gesture.state {
        case .began:
            onToolBegin?()
            circle.begin(at: location, width: Self.circleWidth / canvas.zoomScale)
        case .changed:
            circle.extend(to: location)
        case .ended:
            finishCircle(circle.points)
        default:
            circle.clear()
        }
    }

    /// Reports the passage that a line in document points goes around. The line stays until `clearCircle()`.
    func finishCircle(_ line: [CGPoint]) {
        let heights = line.map(\.y)
        guard let top = heights.min(), let bottom = heights.max(),
              let index = layout.pageIndex(nearestTo: (top + bottom) / 2)
        else { return }
        let toDocument = layout.transform(ofPageAt: index)
        let toPage = toDocument.inverted()
        guard let region = CircledRegion.bounds(of: line.map { $0.applying(toPage) }, pageSize: pages[index].size.cgSize) else {
            circle.clear()
            return
        }
        let place = pagesView.convert(region.applying(toDocument), to: self)
        onCircle?(CircledPassage(pageID: pages[index].id, region: region, place: place))
    }

    /// Takes the line away once its passage has been explained.
    func clearCircle() {
        if ![.began, .changed].contains(circleGesture.state) {
            circle.clear()
        }
    }

    // MARK: Scribbling

    private enum ScribbleMetrics {
        /// How far on the screen a scribble runs at least before it turns back.
        static let stretch: CGFloat = 10
        static let fadeDuration: TimeInterval = 0.25
    }

    /// A stroke of the pen that scribbles over ink takes away the strokes it covers, and itself.
    ///
    /// The stroke has been reported as drawn, so that taking the ink away is a step of its own:
    /// undoing it brings the ink back with the scribble on it, and undoing again takes the scribble.
    ///
    /// - Parameters:
    ///   - stroke: The stroke as the pen drew it.
    ///   - parts: The strokes it became at the edges of the pages it crosses.
    private func eraseScribbled(by stroke: PKStroke, drawnAs parts: [PKStroke]) {
        guard stroke.shape == nil else { return }
        let line = stroke.shownPoints
        let stretch = ScribbleMetrics.stretch / canvas.zoomScale
        let scribble = Scribble(line, stretch: stretch, width: stroke.lineWidthInDrawing)
        let strokes = canvas.drawing.strokes
        let partIDs = Set(parts.map(\.id))
        let beneath: [(PKStroke, Scribble.Coverage)] = if let scribble, let firstPart = strokes.firstIndex(where: { partIDs.contains($0.id) }) {
            strokes[..<firstPart]
                .filter { $0.renderBounds.intersects(scribble.bounds) }
                .map { ($0, scribble.coverage(of: $0.shownPoints, width: $0.lineWidthInDrawing)) }
        } else {
            []
        }
        DiagnosticsLog.shared?.record("scribble", ScribbleRecord(
            stroke: stroke.id, measure: Scribble.measure(line, stretch: stretch), stretch: stretch, beneath: beneath
        ))
        let covered = beneath.filter { $0.1.isCovered }.map(\.0)
        guard !covered.isEmpty else { return }

        let erased = Set(covered.map(\.id)).union(partIDs)
        let remaining = strokes.filter { !erased.contains($0.id) }
        fadeOut(covered + strokes.filter { partIDs.contains($0.id) })
        replaceInk(with: remaining)
        tellNotebook(inkRecord.compare(with: remaining, layout: layout, pageIDs: pageIDs))
        reportedInk = (remaining.count, remaining.last?.id)
    }

    /// Shows strokes that have left the ink for a moment longer, fading away.
    private func fadeOut(_ strokes: [PKStroke]) {
        let drawing = PKDrawing(strokes: strokes)
        let bounds = drawing.bounds
        guard !bounds.isEmpty else { return }
        var image = UIImage()
        // In the colours that the canvas shows it in.
        UITraitCollection(userInterfaceStyle: canvas.overrideUserInterfaceStyle).performAsCurrent {
            image = drawing.image(from: bounds, scale: pixelsPerPoint)
        }
        let fading = UIImageView(image: image)
        fading.frame = bounds
        pagesView.addSubview(fading)
        UIView.animate(withDuration: ScribbleMetrics.fadeDuration, delay: 0, options: [.curveEaseOut]) {
            fading.alpha = 0
        } completion: { _ in
            fading.removeFromSuperview()
        }
    }

    /// PencilKit selects strokes and opens its edit menu on a tap or a long press, whatever the
    /// tool. Here that belongs to the lasso; with the other tools a resting hand must do nothing.
    private func applySelectionGestures() {
        let isSelecting = tools.tool == .lasso
        for recognizer in canvas.selectionGestureRecognizers {
            recognizer.isEnabled = isSelecting
        }
    }

    /// A double tap with two fingers undoes the last step.
    private lazy var undoTap: UITapGestureRecognizer = {
        let tap = UITapGestureRecognizer(target: self, action: #selector(undoLastStep))
        tap.numberOfTouchesRequired = 2
        tap.numberOfTapsRequired = 2
        tap.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber]
        return tap
    }()

    @objc private func undoLastStep() {
        undoManager?.undo()
    }

    override var canBecomeFirstResponder: Bool { true }

    override var undoManager: UndoManager? { delegate?.undoManager }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            reportPendingInk()
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            becomeFirstResponder()
            applySelectionGestures()
        }
    }

    /// PencilKit takes the focus when strokes are selected and accepts typed text there, which
    /// brings a keyboard up over the pages. The focus returns to this view: the selection stays,
    /// and there is nothing to type.
    private func keepKeyboardAway() {
        if canvas.containsFirstResponder {
            becomeFirstResponder()
        }
    }
}

extension PagedCanvasView: PagedCanvasControlling {
    func setPages(_ newPages: [Page]) {
        guard newPages != pages else { return }
        let position = viewportSize == .zero ? nil : readingPosition()
        // What was drawn last is reported while the pages are still where it was drawn.
        reportPendingInk()
        let oldPageIDs = pageIDs
        let oldLayout = layout
        pages = newPages
        pageIDs = newPages.map(\.id)
        indexByPageID = Dictionary(uniqueKeysWithValues: zip(pageIDs, pageIDs.indices))
        lightPages = Set(pages.filter { delegate?.paperAppearance(of: $0, in: .dark) != .dark }.map(\.id))
        layout = PageStackLayout(pageSizes: newPages.map(\.size.cgSize), scale: Self.documentScale)
        currentPageIndex = nil
        for pageID in pageViews.keys.filter({ indexByPageID[$0] == nil }) {
            endDisplaying(pageID)
        }
        moveInk(from: oldPageIDs, in: oldLayout)
        updateAppearance()
        guard viewportSize != .zero else { return }

        applyLayout(zoom: canvas.zoomScale)
        if let position {
            restore(position)
        }
        settle()
    }

    func reportPendingInk() {
        guard hasUnreportedInk, !isToolInUse else { return }
        inkSettling?.cancel()
        inkSettling = nil
        inkDidSettle()
    }

    func setInk(_ stored: [PKStroke], for pageID: Page.ID) {
        deselectShape()
        if arrivedInk[pageID] != nil {
            arrivedInk[pageID] = stored
        }
        guard inkRecord.contains(pageID), let index = indexByPageID[pageID] else { return }
        let strokes = converted(stored, ofPageAt: index)
        let agrees = reportedInk != nil && !hasUnreportedInk
        let ink = DocumentInk.strokes(canvas.drawing.strokes, replacingPageAt: index, with: strokes, layout: layout)
        replaceInk(with: ink)
        inkRecord.set(strokes, for: pageID)
        reportedInk = agrees ? (ink.count, ink.last?.id) : nil
    }

    func scroll(to pageID: Page.ID, animated: Bool) {
        guard viewportSize != .zero, let index = indexByPageID[pageID] else {
            pendingScrollTarget = pageID
            return
        }
        let top = layout.frame(ofPageAt: index).minY - PageStackLayout.Metrics.standard.spacing * layout.scale / 2
        let target = clamped(CGPoint(x: canvas.contentOffset.x, y: top * canvas.zoomScale))
        canvas.setContentOffset(target, animated: animated)
    }

    func reveal(_ pageID: Page.ID) {
        guard let index = indexByPageID[pageID], !layout.frame(ofPageAt: index).intersects(visibleRect) else { return }
        scroll(to: pageID, animated: true)
    }

    func diagnosticsSnapshot() -> CanvasSnapshot {
        CanvasSnapshot(
            zoom: Rounded(canvas.zoomScale, places: 3),
            documentScale: Rounded(Self.documentScale),
            visibleRect: visibleRect.diagnostics,
            pageFrames: pages.indices.map { layout.frame(ofPageAt: $0).diagnostics },
            tools: tools
        )
    }
}

extension PagedCanvasView: PKCanvasViewDelegate {
    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        strokeCountAtToolBegin = canvasView.drawing.strokes.count
        isToolInUse = true
        inkSettling?.cancel()
        inkSettling = nil
        onToolBegin?()
    }


    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        // A held line that has just been replaced is still in the pen's hand.
        guard heldShape == nil, heldLine == nil else { return }
        isToolInUse = false
        settleInk()
    }

    /// The ink is not looked at here. An eraser or a lasso changes it many times while it moves,
    /// and what it did is one step to undo; a stroke may have to be split at the edge of its page
    /// before it is reported; and while the writing goes on, nothing is to hold it up.
    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !isReplacingInk, !discardTapDot() else { return }
        // Ink that changes by anything but the handles of the tapped shape puts the handles away.
        if !isChangingShape {
            deselectShape()
        }
        // Only the pen leaves the ink beneath its strokes as it was.
        if !(canvasView.tool is PKInkingTool) {
            reportedInk = nil
        }
        hasUnreportedInk = true
        if !isToolInUse {
            settleInk()
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        refresh()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            releaseDistantInk(isScrolling: false)
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        releaseDistantInk(isScrolling: false)
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        isZooming = true
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        guard !isApplyingLayout else { return }
        applyZoomToPages()
        updateContentInset()
        refresh()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        DiagnosticsLog.shared?.record("zoom", ["scale": Rounded(scale, places: 3)])
        isZooming = false
        updateAppearance()
        settle()
        showArrivedInk()
    }
}

extension PagedCanvasView: UIPencilInteractionDelegate {
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        DiagnosticsLog.shared?.record("pencilTap", ["preferredAction": UIPencilInteraction.preferredTapAction.rawValue])
        if let shortcut = PencilShortcut(tap: UIPencilInteraction.preferredTapAction) {
            onPencilShortcut?(shortcut)
        }
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard squeeze.phase == .ended else { return }
        DiagnosticsLog.shared?.record("pencilSqueeze", ["preferredAction": UIPencilInteraction.preferredSqueezeAction.rawValue])
        if let shortcut = PencilShortcut(squeeze: UIPencilInteraction.preferredSqueezeAction) {
            onPencilShortcut?(shortcut)
        }
    }
}

extension PencilShortcut {
    /// What a double tap does, given what the user chose for it in the system settings.
    init?(tap action: UIPencilPreferredAction) {
        switch action {
        case .switchEraser: self = .toggleEraser
        case .switchPrevious: self = .selectPreviousTool
        case .showColorPalette, .showInkAttributes, .showContextualPalette: self = .toggleOptions
        default: return nil
        }
    }

    /// What a squeeze does. The system's default, a palette of tools, stands for the AI here, because
    /// the tool bar is always in view.
    init?(squeeze action: UIPencilPreferredAction) {
        if action == .showContextualPalette {
            self = .toggleExplain
        } else {
            self.init(tap: action)
        }
    }
}

/// The PencilKit canvas of a notebook.
private final class InkCanvasView: PKCanvasView {
    var notebookUndoManager: UndoManager?
    /// Called with the place of a touch, or of a pencil that hovers, before any gesture gets it.
    var onTouch: ((CGPoint) -> Void)?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        onTouch?(point)
        return super.hitTest(point, with: event)
    }

    /// PencilKit records its undo steps in the manager it finds here. The notebook's manager records
    /// nothing and passes undoing on to the notebook's own history.
    override var undoManager: UndoManager? { notebookUndoManager }

    /// Whether the canvas or one of the views PencilKit keeps in it has the focus.
    var containsFirstResponder: Bool {
        func hasFocus(_ view: UIView) -> Bool {
            view.isFirstResponder || view.subviews.contains(where: hasFocus)
        }
        return hasFocus(self)
    }

    /// The taps and long presses with which PencilKit selects strokes and opens its edit menu.
    ///
    /// They are found by what they are, not by name: tap and long-press recognizers on the views
    /// that PencilKit itself puts into the canvas.
    var selectionGestureRecognizers: [UIGestureRecognizer] {
        let pencilKit = Bundle(for: PKCanvasView.self)
        func recognizers(in view: UIView) -> [UIGestureRecognizer] {
            let own = Bundle(for: type(of: view)) == pencilKit ? view.gestureRecognizers ?? [] : []
            return own + view.subviews.flatMap(recognizers)
        }
        return subviews.flatMap(recognizers).filter { recognizer in
            recognizer !== drawingGestureRecognizer
                && (recognizer is UITapGestureRecognizer || recognizer is UILongPressGestureRecognizer)
        }
    }
}

extension PagedCanvasView: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === shapeDragGesture else { return true }
        let place = touch.location(in: shapeHandles)
        // The pen takes hold of the knobs only: on the line it writes.
        let isHeld = touch.type == .pencil ? shapeHandles.knob(near: place) != nil : isOnTappedShape(place)
        guard isHeld else { return false }
        // What draws must not draw while it drags the shape.
        canvas.drawingGestureRecognizer.isEnabled = false
        return true
    }

    /// The eraser and the circle let the canvas scroll and zoom, so that a second finger can take over from them.
    /// The tap on a shape is recognised beside the pen's own stroke.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer === shapeTap
            || (gestureRecognizer === eraserGesture || gestureRecognizer === circleGesture) && (other === canvas.panGestureRecognizer || other === canvas.pinchGestureRecognizer)
    }
}
