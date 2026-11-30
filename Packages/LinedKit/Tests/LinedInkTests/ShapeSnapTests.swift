import CoreGraphics
import Testing
@testable import LinedInk

struct ShapeSnapTests {
    private let line = RecognizedShape.polyline(corners: [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100)], isClosed: false)

    @Test func anEndNearAnotherLinesEndClingsToIt() {
        let snap = ShapeSnap(shapes: [line], reach: 10)
        #expect(snap.snapped(CGPoint(x: 306, y: 94)) == CGPoint(x: 300, y: 100))
    }

    @Test func anEndNearAnotherLineClingsToTheLine() {
        let snap = ShapeSnap(shapes: [line], reach: 10)
        #expect(snap.snapped(CGPoint(x: 200, y: 107)) == CGPoint(x: 200, y: 100))
    }

    @Test func anEndOutOfReachStaysWhereItIs() {
        let snap = ShapeSnap(shapes: [line], reach: 10)
        #expect(snap.snapped(CGPoint(x: 200, y: 112)) == CGPoint(x: 200, y: 112))
        #expect(snap.snapped(CGPoint(x: 312, y: 100)) == CGPoint(x: 312, y: 100))
    }

    @Test func anEndClingsToACircle() {
        let circle = RecognizedShape.ellipse(center: .zero, semiAxes: CGSize(width: 100, height: 100), rotation: 0)
        let snapped = ShapeSnap(shapes: [circle], reach: 10).snapped(CGPoint(x: 75, y: 75))
        #expect(abs(hypot(snapped.x, snapped.y) - 100) < 0.5)
    }

    @Test func aSideThatIsNearlyHorizontalOrVerticalBecomesSo() {
        let snap = ShapeSnap(shapes: [], reach: 10)
        let start = CGPoint(x: 50, y: 50)
        #expect(snap.snapped(CGPoint(x: 250, y: 58), neighbours: [start]) == CGPoint(x: 250, y: 50))
        #expect(snap.snapped(CGPoint(x: 44, y: 250), neighbours: [start]) == CGPoint(x: 50, y: 250))
        #expect(snap.snapped(CGPoint(x: 250, y: 80), neighbours: [start]) == CGPoint(x: 250, y: 80))
    }

    @Test func aLineClingsWithItsEndsAndKeepsItsStart() {
        let snap = ShapeSnap(shapes: [line], reach: 10)
        let drawn = RecognizedShape.polyline(corners: [CGPoint(x: 296, y: 104), CGPoint(x: 304, y: 300)], isClosed: false)
        #expect(snap.snapped(drawn) == .polyline(corners: [CGPoint(x: 300, y: 100), CGPoint(x: 300, y: 300)], isClosed: false))

        let apart = RecognizedShape.polyline(corners: [CGPoint(x: 500, y: 500), CGPoint(x: 700, y: 506)], isClosed: false)
        #expect(snap.snapped(apart) == .polyline(corners: [CGPoint(x: 500, y: 500), CGPoint(x: 700, y: 500)], isClosed: false))
    }

    @Test func aCornerThatIsMovedClingsSeenFromBothItsNeighbours() {
        let snap = ShapeSnap(shapes: [], reach: 10)
        let triangle = RecognizedShape.polyline(corners: [CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 0), CGPoint(x: 100, y: 150)], isClosed: true)
        #expect(snap.movingHandle(of: triangle, at: 2, to: CGPoint(x: 204, y: 150))
            == .polyline(corners: [CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 0), CGPoint(x: 200, y: 150)], isClosed: true))
    }

    @Test func aCircleGrowsFreely() {
        let circle = RecognizedShape.ellipse(center: .zero, semiAxes: CGSize(width: 50, height: 50), rotation: 0)
        let snap = ShapeSnap(shapes: [line], reach: 10)
        #expect(snap.movingHandle(of: circle, at: 0, to: CGPoint(x: 98, y: 0)) == circle.movingHandle(at: 0, to: CGPoint(x: 98, y: 0)))
    }
}
