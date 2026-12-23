import LinedLayout
import LinedModel
import LinedRendering
import PencilKit
import Testing
import UIKit
@testable import Lined

@MainActor
struct ExplainTests {
    private func circle(around center: CGPoint, radius: CGFloat) -> [CGPoint] {
        stride(from: 0, through: 2 * CGFloat.pi, by: 0.1).map {
            CGPoint(x: center.x + cos($0) * radius, y: center.y + sin($0) * radius)
        }
    }

    @Test func aCircleNamesThePassageOnItsPageAndLeavesNoInk() async throws {
        let harness = try await CanvasHarness()
        defer { harness.close() }
        var passages: [CircledPassage] = []
        harness.view.onCircle = { passages.append($0) }
        harness.view.tools.select(.explain)

        let toDocument = harness.layout.transform(ofPageAt: 1)
        harness.view.finishCircle(circle(around: CGPoint(x: 200, y: 100), radius: 50).map { $0.applying(toDocument) })
        try await harness.settle()

        let passage = try #require(passages.first)
        #expect(passages.count == 1)
        #expect(passage.pageID == harness.pages[1].id)
        #expect(abs(passage.region.midX - 200) < 1 && abs(passage.region.midY - 100) < 1)
        #expect(passage.region.width >= 100 && passage.region.width < 130)
        #expect(harness.canvas.drawing.strokes.isEmpty)
        #expect(harness.reports.isEmpty)
    }

    @Test func aTapExplainsNothing() async throws {
        let harness = try await CanvasHarness()
        defer { harness.close() }
        var count = 0
        harness.view.onCircle = { _ in count += 1 }
        harness.view.finishCircle([CGPoint(x: 300, y: 300)])
        #expect(count == 0)
    }

    @Test func onlyTheToolsOfPencilKitDraw() async throws {
        let harness = try await CanvasHarness()
        defer { harness.close() }
        for (tool, draws) in [(DrawingTool.explain, false), (.pen, true), (.eraser, false), (.lasso, true)] {
            harness.view.tools.select(tool)
            #expect(harness.canvas.drawingGestureRecognizer.isEnabled == draws)
        }
    }

    @Test func aSqueezeSwitchesToTheAIUnlessTheUserChoseOtherwise() {
        #expect(PencilShortcut(squeeze: .showContextualPalette) == .toggleExplain)
        #expect(PencilShortcut(squeeze: .switchEraser) == .toggleEraser)
        #expect(PencilShortcut(squeeze: .ignore) == nil)
        #expect(PencilShortcut(squeeze: .runSystemShortcut) == nil)
        #expect(PencilShortcut(tap: .showContextualPalette) == .toggleOptions)
    }

    @Test func thePicturesShowThePassageLargeAndItsWholePage() async throws {
        let size = PageSize.a4(.portrait).cgSize
        func picture(of passage: CGRect?) async -> CGImage? {
            await PagePictureForAI.jpeg(
                of: passage, pageSize: size, background: PaperBackgroundRenderer(template: .lined), drawing: PKDrawing()
            ).flatMap(UIImage.init)?.cgImage
        }
        let passage = try #require(await picture(of: CGRect(x: 100, y: 100, width: 300, height: 150)))
        let page = try #require(await picture(of: nil))
        #expect(passage.width == 1200 && passage.height == 600)
        #expect(page.height == 1500)
    }

    @Test func nothingOffersTheAIWithoutAYes() throws {
        let name = "test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let keychain = Keychain(account: name)
        defer { keychain.write(nil) }
        keychain.write("https://lined.example.com/#token")

        let assistant = AssistantModel(keychain: keychain, defaults: defaults)
        #expect(assistant.isWanted == nil && assistant.client == nil)
        assistant.isWanted = true
        #expect(assistant.client != nil)
        assistant.isWanted = false
        #expect(assistant.client == nil)
        #expect(AssistantModel(keychain: keychain, defaults: defaults).isWanted == false)

        let toolBar = ToolBarModel(defaults: defaults)
        toolBar.perform(.toggleExplain)
        #expect(toolBar.settings.tool == .explain)
        toolBar.offersAI = false
        #expect(toolBar.settings.tool == .pen && !toolBar.tools.contains(.explain))
        toolBar.perform(.toggleExplain)
        #expect(toolBar.settings.tool == .pen && toolBar.isShowingOptions)
    }

    @Test func theAccessLinkIsKeptUntilDisconnecting() {
        let keychain = Keychain(account: "test-\(UUID().uuidString)")
        defer { keychain.write(nil) }
        #expect(AssistantModel(keychain: keychain).connection == nil)
        keychain.write("https://lined.example.com/#token")
        let assistant = AssistantModel(keychain: keychain)
        #expect(assistant.connection?.baseURL.host() == "lined.example.com")
        assistant.disconnect()
        #expect(AssistantModel(keychain: keychain).connection == nil)
    }
}
