import LinedLayout
import LinedModel
import LinedRendering
import PencilKit
import Testing
import UIKit
@testable import Lined

/// Dark paper is a view of a page: whatever the canvas shows, the notebook gets the pen's own colours.
@MainActor
struct DarkPaperTests {
    private let black = InkColor.black.uiColor
    private let blackOnDark = InkColor.black.uiColor.forOtherAppearance

    private func isSame(_ first: UIColor?, _ second: UIColor) -> Bool {
        guard let first = first?.cgColor.components, let second = second.cgColor.components, first.count == second.count else { return false }
        return zip(first, second).allSatisfy { abs($0 - $1) < 0.002 }
    }

    private func line(onPageAt index: Int, of canvas: CanvasHarness, color: UIColor) -> PKStroke {
        let frame = canvas.layout.frame(ofPageAt: index)
        let line = PKStroke.line(from: CGPoint(x: frame.minX + 100, y: frame.minY + 100), to: CGPoint(x: frame.minX + 400, y: frame.minY + 160))
        return PKStroke(ink: PKInk(.monoline, color: color), path: line.path)
    }

    @Test func everyPenColorComesBackFromTheOtherAppearance() {
        for color in InkColor.allCases {
            #expect(isSame(color.uiColor.forOtherAppearance.forOtherAppearance, color.uiColor), "\(color)")
            #expect(PKInk(.monoline, color: color.uiColor).isConvertedPenColor == false)
            #expect(PKInk(.monoline, color: color.uiColor.forOtherAppearance).isConvertedPenColor == true)
        }
        #expect(PKInk(.monoline, color: .cyan).isConvertedPenColor == nil)
    }

    @Test func blackInkIsPureWhiteOnDarkPaper() {
        #expect(isSame(blackOnDark, UIColor(red: 1, green: 1, blue: 1, alpha: 1)))
    }

    @Test func inkOnDarkPaperKeepsItsColor() async throws {
        let canvas = try await CanvasHarness(style: .dark)
        defer { canvas.close() }
        #expect(canvas.canvas.overrideUserInterfaceStyle == .dark)

        try await canvas.draw(line(onPageAt: 0, of: canvas, color: black))

        #expect(isSame(canvas.canvas.drawing.strokes.first?.ink.color, black))
        #expect(isSame(canvas.reports.first?.first?.after.first?.ink.color, black))
    }

    @Test func aNotebookWithoutPaperStaysLight() async throws {
        let canvas = try await CanvasHarness(pdfPages: [0, 1, 2], style: .dark)
        defer { canvas.close() }
        #expect(canvas.canvas.overrideUserInterfaceStyle == .light)
    }

    @Test func inkOnPDFPagesBesideDarkPaperReachesTheNotebookInItsOwnColor() async throws {
        let stored = PKStroke.line(from: CGPoint(x: 50, y: 50), to: CGPoint(x: 200, y: 50))
        let ink = PKStroke(ink: PKInk(.monoline, color: black), path: stored.path)
        let canvas = try await CanvasHarness(pdfPages: [0], storedInk: [0: [ink], 1: [ink]], style: .dark)
        defer { canvas.close() }

        // PencilKit turns the colour the canvas holds into the one the page has.
        #expect(isSame(canvas.canvas.drawing.strokes.first?.ink.color, blackOnDark))
        #expect(isSame(canvas.canvas.drawing.strokes.last?.ink.color, black))

        try await canvas.draw(line(onPageAt: 0, of: canvas, color: blackOnDark))

        let change = try #require(canvas.reports.first?.first)
        #expect(canvas.reports.count == 1 && change.pageID == canvas.pages[0].id)
        #expect(change.before.count == 1 && change.after.count == 2)
        #expect((change.before + change.after).allSatisfy { isSame($0.ink.color, black) })

        // Undoing hands the notebook's ink back to the canvas.
        canvas.view.setInk(change.before, for: change.pageID)
        try await canvas.settle()
        #expect(canvas.canvas.drawing.strokes.count == 2)
        #expect(canvas.canvas.drawing.strokes.count { isSame($0.ink.color, blackOnDark) } == 1)
    }

    @Test func aStrokeTakesTheColorsOfThePageItEndsUpOn() async throws {
        let canvas = try await CanvasHarness(pdfPages: [1], style: .dark)
        defer { canvas.close() }
        let (paper, pdf) = (canvas.layout.frame(ofPageAt: 0), canvas.layout.frame(ofPageAt: 1))
        let across = PKStroke.line(from: CGPoint(x: paper.midX, y: paper.maxY - 80), to: CGPoint(x: paper.midX, y: pdf.minY + 80))

        try await canvas.draw(PKStroke(ink: PKInk(.monoline, color: black), path: across.path))

        let strokes = canvas.canvas.drawing.strokes
        #expect(strokes.count == 2)
        #expect(isSame(strokes.first?.ink.color, black) && isSame(strokes.last?.ink.color, blackOnDark))
        #expect(canvas.reports.count == 1)
        #expect(canvas.reports[0].flatMap(\.after).allSatisfy { isSame($0.ink.color, black) })
    }

    @Test func switchingTheAppearanceChangesNothingInTheNotebook() async throws {
        let canvas = try await CanvasHarness(pdfPages: [1])
        defer { canvas.close() }
        try await canvas.draw(line(onPageAt: 0, of: canvas, color: black))
        try await canvas.draw(line(onPageAt: 1, of: canvas, color: black))
        #expect(canvas.reports.count == 2)

        try await canvas.setStyle(.dark)
        #expect(canvas.canvas.overrideUserInterfaceStyle == .dark)
        #expect(isSame(canvas.canvas.drawing.strokes.last?.ink.color, blackOnDark))
        try await canvas.setStyle(.light)
        #expect(canvas.canvas.overrideUserInterfaceStyle == .light)
        #expect(canvas.canvas.drawing.strokes.allSatisfy { isSame($0.ink.color, black) })
        #expect(canvas.reports.count == 2)

        // What is drawn afterwards is still a step of its own on its page alone.
        try await canvas.draw(line(onPageAt: 0, of: canvas, color: black))
        #expect(canvas.reports.count == 3)
        #expect(canvas.reports.last?.count == 1 && canvas.reports.last?.first?.after.count == 2)
    }
}
