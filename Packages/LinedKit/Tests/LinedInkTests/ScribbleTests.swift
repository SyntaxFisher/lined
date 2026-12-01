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

    /// Loops down and up between `top` and `bottom`, each turning in a half circle of `radius`,
    /// moving right from `x` by `advance` with each.
    static func loops(_ count: Int, x: CGFloat, top: CGFloat, bottom: CGFloat, radius: CGFloat = 6, advance: CGFloat = 4) -> [CGPoint] {
        var points: [CGPoint] = []
        for loop in 0..<count {
            let left = x + CGFloat(loop) * advance
            points += line(from: CGPoint(x: left, y: top + radius), to: CGPoint(x: left, y: bottom - radius))
            points += (1...12).map { step in
                let angle = CGFloat.pi * CGFloat(step) / 12
                return CGPoint(x: left + radius - radius * cos(angle), y: bottom - radius + radius * sin(angle))
            }
            points += line(from: CGPoint(x: left + 2 * radius, y: bottom - radius), to: CGPoint(x: left + 2 * radius, y: top + radius))
            points += (1...12).map { step in
                let angle = CGFloat.pi * CGFloat(step) / 12
                return CGPoint(x: left + radius + radius * cos(angle) + advance * CGFloat(step) / 12, y: top + radius - radius * sin(angle))
            }
        }
        return points
    }

    /// A quick scribble in narrow loops over a digit, as an Apple Pencil drew it, in screen points.
    static let narrowLoops: [CGPoint] = [
        (18, 31.9), (31.7, 4.4), (26.9, 16.1), (18.6, 43.5), (13.6, 74.6), (15, 79.9), (17, 79.4), (21.9, 73.5),
        (28.9, 59), (34.6, 43.2), (40.3, 16.8), (40.5, 4.3), (37.9, 11.1), (32.4, 28.2), (22.3, 57.9), (12.1, 94.1),
        (13.6, 96.1), (15.8, 94.1), (23.3, 81.4), (34.4, 57.3), (42.8, 28.4), (46.2, 11.1), (42.5, 16.6), (33.6, 33.5),
        (18.9, 59.8), (11.8, 82.7),
    ].map { CGPoint(x: $0.0, y: $0.1) }

    static func line(from start: CGPoint, to end: CGPoint) -> [CGPoint] {
        (0...20).map { start.interpolated(to: end, by: CGFloat($0) / 20) }
    }
}

struct ScribbleTests {
    @Test func aLineScribbledBackAndForthIsAScribble() {
        #expect(Scribble(Hand.zigzag(x: 100, top: 100, bottom: 130, strokes: 8), stretch: 10, width: 2) != nil)
    }

    @Test func turnsBackCountHoweverRoundTheyAre() {
        #expect(Scribble(Hand.loops(3, x: 100, top: 100, bottom: 140), stretch: 10, width: 2) != nil)
        #expect(Scribble(Hand.loops(3, x: 100, top: 100, bottom: 140, radius: 10), stretch: 10, width: 2) != nil)
        #expect(Scribble(Hand.narrowLoops, stretch: 10, width: 2) != nil)
    }

    @Test func aLineThatTurnsBackOnlyAFewTimesIsNoScribble() {
        #expect(Scribble(Hand.zigzag(x: 100, top: 100, bottom: 130, strokes: 3), stretch: 10, width: 2) == nil)
        #expect(Scribble(Hand.arches(2, x: 100, baseline: 120), stretch: 10, width: 2) == nil)
        #expect(Scribble(Hand.line(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 300, y: 40)), stretch: 10, width: 2) == nil)
        let circle = (0...100).map { CGPoint(x: 200 + 60 * cos(CGFloat($0) * 0.07), y: 200 + 60 * sin(CGFloat($0) * 0.07)) }
        #expect(Scribble(circle, stretch: 10, width: 2) == nil)
    }

    @Test func aMeasureTellsWhyALineIsOrIsNoScribble() {
        let zigzag = Scribble.measure(Hand.zigzag(x: 100, top: 100, bottom: 130, strokes: 8), stretch: 10)
        #expect(zigzag.isScribble)
        #expect(zigzag.reversals == 7)
        #expect(zigzag.backAndForth > 0.9)

        let circle = Scribble.measure((0...300).map { CGPoint(x: 30 * cos(CGFloat($0) * 0.07), y: 30 * sin(CGFloat($0) * 0.07)) }, stretch: 10)
        #expect(!circle.isScribble)
        #expect(circle.backAndForth < 0.1)

        #expect(Scribble.measure([CGPoint(x: 1, y: 1)], stretch: 10) == Scribble.Measure(length: 0, backAndForth: 0, reversals: 0))
    }

    @Test func aCoverageTellsHowMuchOfAStrokeLiesUnderTheScribble() throws {
        let scribble = try #require(Scribble(Hand.zigzag(x: 100, top: 100, bottom: 130, strokes: 10), stretch: 10, width: 2))

        let beneath = scribble.coverage(of: Hand.line(from: CGPoint(x: 110, y: 110), to: CGPoint(x: 140, y: 120)), width: 2)
        #expect(beneath.part == 1)
        #expect(beneath.isCovered)
        let crossed = scribble.coverage(of: Hand.line(from: CGPoint(x: 130, y: 50), to: CGPoint(x: 130, y: 128)), width: 2)
        #expect(crossed.part < 0.5)
        #expect(crossed.isCrossed == true)
        #expect(crossed.isCovered)
        let apart = scribble.coverage(of: Hand.line(from: CGPoint(x: 300, y: 110), to: CGPoint(x: 340, y: 110)), width: 2)
        #expect(apart == Scribble.Coverage(part: 0, isCrossed: nil))
    }

    @Test func aLineThatGoesRoundAgainAndAgainIsNoScribble() {
        let circles = (0...300).map { CGPoint(x: 200 + 30 * cos(CGFloat($0) * 0.07), y: 200 + 30 * sin(CGFloat($0) * 0.07)) }
        #expect(Scribble(circles, stretch: 10, width: 2) == nil)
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
