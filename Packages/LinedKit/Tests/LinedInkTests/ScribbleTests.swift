import CoreGraphics
import Foundation
import Testing
@testable import LinedInk

/// A hand that scribbles up and down while it moves along, or writes.
private enum Hand {
    /// Strokes up and down between `top` and `bottom`, moving right from `x` by `advance` with each.
    static func zigzag(x: CGFloat, top: CGFloat, bottom: CGFloat, strokes: Int, advance: CGFloat = 6) -> [CGPoint] {
        var points: [CGPoint] = []
        for index in 0...strokes {
            let end = CGPoint(x: x + CGFloat(index) * advance, y: index.isMultiple(of: 2) ? bottom : top)
            if let start = points.last {
                points += (1...12).map { start.interpolated(to: end, by: CGFloat($0) / 12) }
            } else {
                points.append(end)
            }
        }
        return points
    }

    /// Arches like those of the letter m, side by side.
    static func arches(_ count: Int, x: CGFloat, baseline: CGFloat, width: CGFloat = 12, height: CGFloat = 14) -> [CGPoint] {
        var points = [CGPoint(x: x, y: baseline)]
        for arch in 0..<count {
            let left = x + CGFloat(arch) * width
            points += (1...16).map { step in
                let angle = CGFloat.pi * CGFloat(step) / 16
                return CGPoint(x: left + width / 2 - width / 2 * cos(angle), y: baseline - height * sin(angle))
            }
        }
        return points
    }

    static func line(from start: CGPoint, to end: CGPoint) -> [CGPoint] {
        (0...20).map { start.interpolated(to: end, by: CGFloat($0) / 20) }
    }
}

struct ScribbleTests {
    @Test func aLineScribbledBackAndForthIsAScribble() {
        #expect(Scribble(Hand.zigzag(x: 100, top: 100, bottom: 130, strokes: 8), stretch: 10, width: 2) != nil)
    }

    @Test func aLineThatTurnsBackOnlyAFewTimesIsNoScribble() {
        #expect(Scribble(Hand.zigzag(x: 100, top: 100, bottom: 130, strokes: 3), stretch: 10, width: 2) == nil)
        #expect(Scribble(Hand.arches(2, x: 100, baseline: 120), stretch: 10, width: 2) == nil)
        #expect(Scribble(Hand.line(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 300, y: 40)), stretch: 10, width: 2) == nil)
        let circle = (0...100).map { CGPoint(x: 200 + 60 * cos(CGFloat($0) * 0.07), y: 200 + 60 * sin(CGFloat($0) * 0.07)) }
        #expect(Scribble(circle, stretch: 10, width: 2) == nil)
    }

    @Test func turnsBackShorterThanAStretchDoNotCount() {
        #expect(Scribble(Hand.zigzag(x: 100, top: 100, bottom: 106, strokes: 10, advance: 2), stretch: 10, width: 2) == nil)
        #expect(Scribble(Hand.zigzag(x: 100, top: 100, bottom: 106, strokes: 10, advance: 2), stretch: 4, width: 2) != nil)
    }

    @Test func aScribbleCoversTheStrokesItLiesOver() throws {
        let scribble = try #require(Scribble(Hand.zigzag(x: 100, top: 100, bottom: 130, strokes: 10), stretch: 10, width: 2))

        // A letter beneath it, and a tall one whose top stands out but which it crosses.
        #expect(scribble.covers(Hand.arches(1, x: 110, baseline: 128, height: 20), width: 2))
        #expect(scribble.covers(Hand.line(from: CGPoint(x: 130, y: 70), to: CGPoint(x: 130, y: 128)), width: 2))
        // A dot within it.
        #expect(scribble.covers([CGPoint(x: 120, y: 115)], width: 3))
    }

    @Test func aScribbleLeavesWhatItOnlyTouches() throws {
        let scribble = try #require(Scribble(Hand.zigzag(x: 100, top: 100, bottom: 130, strokes: 10), stretch: 10, width: 2))

        // The next word, a line it crosses on its way and writing below.
        #expect(!scribble.covers(Hand.arches(2, x: 162, baseline: 128), width: 2))
        #expect(!scribble.covers(Hand.line(from: CGPoint(x: 20, y: 115), to: CGPoint(x: 400, y: 115)), width: 2))
        #expect(!scribble.covers(Hand.arches(3, x: 100, baseline: 170), width: 2))
    }
}
