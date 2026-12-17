import CoreGraphics
import Foundation
import Testing
@testable import LinedInk

struct LineSmootherTests {
    private static let detail: CGFloat = 5
    private static let spacing: CGFloat = 4

    private func smoothed(_ line: [CGPoint]) -> [CGPoint] {
        LineSmoother.splineControlPoints(for: line, detail: Self.detail, spacing: Self.spacing)
    }

    /// Points along an arc whose radius trembles by `tremble`.
    private func arc(radius: CGFloat, from start: CGFloat = 0, sweep: CGFloat, tremble: CGFloat, waves: CGFloat = 15) -> [CGPoint] {
        (0...200).map { step in
            let angle = start + sweep * CGFloat(step) / 200
            let distance = radius + tremble * sin(waves * angle)
            return CGPoint(x: distance * cos(angle), y: distance * sin(angle))
        }
    }

    /// How much the directions from point to point turn in all. A clean arc turns as much as its sweep.
    private func turning(of points: [CGPoint]) -> CGFloat {
        let steps = zip(points, points.dropFirst()).filter { $0 != $1 }.map { atan2($1.y - $0.y, $1.x - $0.x) }
        return zip(steps, steps.dropFirst()).reduce(0) { $0 + abs(remainder($1.1 - $1.0, 2 * .pi)) }
    }

    private func distance(from point: CGPoint, to line: [CGPoint]) -> CGFloat {
        zip(line, line.dropFirst()).map { ShapeRecognizer.distance(from: point, toSegmentFrom: $0, to: $1) }.min() ?? .infinity
    }

    @Test(arguments: [(radius: 120, sweep: 0.9, tremble: 1.2), (radius: 30, sweep: 1.5, tremble: 0.5)] as [(radius: CGFloat, sweep: CGFloat, tremble: CGFloat)])
    func aTremblingBowOrLoopBendsEvenlyWhereItWasDrawn(radius: CGFloat, sweep: CGFloat, tremble: CGFloat) {
        let drawn = arc(radius: radius, sweep: sweep * .pi, tremble: tremble)
        let clean = smoothed(drawn)

        #expect(turning(of: drawn) > 1.5 * sweep * .pi)
        #expect(abs(turning(of: clean) - sweep * .pi) < 0.1 * sweep * .pi)
        #expect(clean.allSatisfy { abs(hypot($0.x, $0.y) - radius) < 1.5 * tremble })
        #expect(clean.first == drawn.first && clean.last == drawn.last)
    }

    @Test func noPointMovesFurtherThanTheFinestDetail() {
        let drawn = arc(radius: 900, sweep: .pi, tremble: 20, waves: 9)
        let clean = smoothed(drawn)
        #expect(drawn.allSatisfy { distance(from: $0, to: clean) <= Self.detail + 0.5 })
    }

    @Test func aWaveKeepsItsBows() {
        let drawn = (0...300).map { CGPoint(x: CGFloat($0), y: 40 * sin(CGFloat($0) / 300 * 4 * .pi)) }
        let clean = smoothed(drawn)
        #expect(abs((clean.map(\.y).max() ?? 0) - 40) < 3)
        #expect(abs((clean.map(\.y).min() ?? 0) + 40) < 3)
    }

    @Test func aSharpCornerStaysSharpBetweenBows() {
        // Two arches that meet in a point, as in an m.
        let arch = arc(radius: 50, from: .pi, sweep: .pi, tremble: 0.5)
        let drawn = arch + arch.dropFirst().map { CGPoint(x: $0.x + 100, y: $0.y) }
        let clean = smoothed(drawn)

        let corner = CGPoint(x: 50, y: 0)
        let nearest = clean.min { $0.distance(to: corner) < $1.distance(to: corner) }!
        #expect(nearest.distance(to: corner) < 1)
        #expect(clean.count { $0 == nearest } == 3)
    }

    @Test func aNarrowLoopHasNoCorner() {
        let clean = smoothed(arc(radius: 8, sweep: 1.5 * .pi, tremble: 0))
        let inner = clean.dropFirst(3).dropLast(3)
        #expect(Set(inner.map(\.x)).count == inner.count)
    }

    @Test func thePensRestLeavesNoHook() {
        let drawn = arc(radius: 100, sweep: 0.8 * .pi, tremble: 0)
        let end = drawn[drawn.count - 1]
        let rest = (0..<30).map { CGPoint(x: end.x + 1.5 * cos(CGFloat($0)), y: end.y + 1.5 * sin(CGFloat($0) * 1.7)) }
        #expect(abs(turning(of: smoothed(drawn + rest)) - 0.8 * .pi) < 0.3)
    }

    @Test func aHookWhereThePenLandedDoesNotKeepTheLineFromBeingSmoothed() {
        let drawn = arc(radius: 70, sweep: 1.5 * .pi, tremble: 1)
        let hook = (1...4).reversed().map { CGPoint(x: drawn[0].x - 0.3, y: drawn[0].y + CGFloat($0)) }
        #expect(abs(turning(of: smoothed([drawn[0]] + hook.reversed() + hook + drawn)) - 1.5 * .pi) < 0.15 * 1.5 * .pi)
    }

    @Test func aSmoothedLineIsNoShape() {
        #expect(RecognizedShape(splineControlPoints: smoothed(arc(radius: 120, sweep: 0.9 * .pi, tremble: 1))) == nil)
    }

    @Test func aLineWithoutLengthStaysAsItIs() {
        let dot = [CGPoint(x: 3, y: 4), CGPoint(x: 3, y: 4)]
        #expect(smoothed(dot) == dot)
        #expect(smoothed([]).isEmpty)
    }
}
