import CoreGraphics
import Foundation

/// Makes a line drawn by hand clean and leaves it where it is.
///
/// Between its ends and its sharp corners, which stay in place, the line becomes the most evenly
/// bending curve that nowhere strays further from what was drawn than a small part of its length.
/// What was drawn as a bow, a loop or a wave stays one; only the tremble of the hand goes.
public enum LineSmoother {
    private enum Tolerance {
        /// How far a line may move at most, as a part of its length for each full turn it makes. A
        /// line of many small turns, like a word, moves by a part of the size of these.
        static let shift: CGFloat = 0.006
        /// A line that turns at least this much within its finest detail has a corner there.
        static let cornerTurn: CGFloat = 80 * .pi / 180
        /// Most of a corner's turn lies in its very middle; a narrow arc turns evenly.
        static let cornerCoreTurn: CGFloat = 65 * .pi / 180
    }

    /// Where a pen draws nothing on purpose, in parts of the finest detail.
    ///
    /// Neither may be less than one: a hook this close to an end of the line is not found as a
    /// corner, and a curve that has to follow it is too soft to smooth the rest of the line.
    private enum Settling {
        /// How far the pen slides as it lands.
        static let landing: CGFloat = 1
        /// How far the pen wanders about where it rests.
        static let rest: CGFloat = 1.2
    }

    private enum Stiffness {
        /// Takes out what is shorter than about twelve points, to tell how much a line turns.
        static let light = 50.0
        /// The search for the stiffest curve runs over the powers of ten in this range. Beyond it
        /// the numbers of the equations are too far apart to solve them exactly.
        static let exponents = -2.0...11.0
        static let searchSteps = 16
    }

    /// The control points of a uniform cubic spline that draws the smoothed line.
    ///
    /// - Parameters:
    ///   - line: The points of the line as drawn.
    ///   - detail: The size of the finest detail a hand draws on purpose at the current zoom. The
    ///     line moves by no more than that.
    ///   - spacing: How far apart the control points lie at most.
    public static func splineControlPoints(for line: [CGPoint], detail: CGFloat, spacing: CGFloat) -> [CGPoint] {
        let line = settled(line, detail: detail)
        let length = self.length(of: line)
        guard length > 0 else { return line }
        let fine = ShapeRecognizer.resampled(line, length: length, count: max(3, Int((length / detail * 4).rounded(.up)) + 1))
        let stops = [0] + corners(of: fine, window: 4) + [fine.count - 1]

        var points: [CGPoint] = []
        for (start, end) in zip(stops, stops.dropFirst()) {
            let part = smoothed(Array(fine[start...end]), detail: detail, spacing: min(spacing, detail * 0.8))
            // A spline passes through a point, and turns sharply there, where it comes three times.
            points += [part[0], part[0]] + part.dropLast()
        }
        let end = fine[fine.count - 1]
        return points + [end, end, end]
    }

    /// The line without what the pen did while it landed and while it came to rest: it leads
    /// straight from its first point, and to its last, to where the pen was clear of them.
    ///
    /// - Parameter detail: As for `splineControlPoints(for:detail:spacing:)`.
    public static func settled(_ line: [CGPoint], detail: CGFloat) -> [CGPoint] {
        guard let first = line.first, let last = line.last,
              let start = line.firstIndex(where: { $0.distance(to: first) > Settling.landing * detail }),
              let end = line.lastIndex(where: { $0.distance(to: last) > Settling.rest * detail }), start <= end
        else { return line }
        return [first] + line[start...end] + [last]
    }

    /// The indices of the points where the line turns sharply, judged by its way over `window`
    /// points before and after.
    private static func corners(of points: [CGPoint], window: Int) -> [Int] {
        guard points.count > 2 * window else { return [] }
        let turns = points.indices.map { index -> CGFloat in
            guard index >= window, index + window < points.count,
                  turn(points[index - window / 2], points[index], points[index + window / 2]) >= Tolerance.cornerCoreTurn
            else { return 0 }
            return turn(points[index - window], points[index], points[index + window])
        }
        return turns.indices.filter { index in
            guard turns[index] >= Tolerance.cornerTurn else { return false }
            let before = turns[max(0, index - window)..<index]
            let after = turns[(index + 1)..<min(turns.count, index + window + 1)]
            return before.allSatisfy { $0 < turns[index] } && after.allSatisfy { $0 <= turns[index] }
        }
    }

    /// The stiffest curve between the ends of a line without corners that stays close to it.
    private static func smoothed(_ line: [CGPoint], detail: CGFloat, spacing: CGFloat) -> [CGPoint] {
        let length = self.length(of: line)
        let count = max(8, Int((length / spacing).rounded(.up)) + 1)
        let drawn = ShapeRecognizer.resampled(line, length: length, count: count)

        let light = curve(along: drawn, stiffness: Stiffness.light)
        let turning = zip(light, zip(light.dropFirst(), light.dropFirst(2))).reduce(0) { $0 + turn($1.0, $1.1.0, $1.1.1) }
        let reach = min(detail, Tolerance.shift * length / max(1, turning / (2 * .pi)))

        var exponents = Stiffness.exponents
        var best = drawn
        for _ in 0..<Stiffness.searchSteps {
            let middle = (exponents.lowerBound + exponents.upperBound) / 2
            let candidate = curve(along: drawn, stiffness: pow(10, middle))
            if strays(candidate, from: drawn, by: reach) {
                exponents = exponents.lowerBound...middle
            } else {
                best = candidate
                exponents = middle...exponents.upperBound
            }
        }
        return best
    }

    /// Whether any point of the drawn line is further than `reach` from the curve made along it.
    private static func strays(_ curve: [CGPoint], from drawn: [CGPoint], by reach: CGFloat) -> Bool {
        (1..<(drawn.count - 1)).contains { index in
            min(
                ShapeRecognizer.distance(from: drawn[index], toSegmentFrom: curve[index - 1], to: curve[index]),
                ShapeRecognizer.distance(from: drawn[index], toSegmentFrom: curve[index], to: curve[index + 1])
            ) > reach
        }
    }

    /// The points that lie close to `points` and whose bending changes little from each to the next.
    ///
    /// They minimise the sum of their squared distances from `points` and, weighted by `stiffness`,
    /// of their squared third differences. An arc has nearly none of these, so it keeps its size
    /// however stiff the curve is. The first and the last point stay where they are.
    private static func curve(along points: [CGPoint], stiffness: Double) -> [CGPoint] {
        let count = points.count
        let difference = [-1.0, 3.0, -3.0, 1.0]
        // The symmetric matrix of the equations: `bands[k][i]` is its entry in row i + k, column i.
        var bands = [[Double]](repeating: [Double](repeating: 0, count: count), count: 4)
        for index in 0..<count { bands[0][index] = 1 }
        for start in 0..<max(0, count - 3) {
            for column in 0..<4 {
                for row in column..<4 {
                    bands[row - column][start + column] += stiffness * difference[row] * difference[column]
                }
            }
        }

        // Positions count from the first point, which keeps the numbers small.
        let origin = points[0]
        var xs = points.map { Double($0.x - origin.x) }
        var ys = points.map { Double($0.y - origin.y) }
        // The first point is the origin and adds nothing to the other equations; the last one does.
        for offset in 1..<4 {
            bands[offset][0] = 0
            let row = count - 1 - offset
            xs[row] -= bands[offset][row] * xs[count - 1]
            ys[row] -= bands[offset][row] * ys[count - 1]
            bands[offset][row] = 0
        }
        bands[0][0] = 1
        bands[0][count - 1] = 1

        // LDLᵀ decomposition, then forward and backward substitution.
        for column in 0..<count {
            let pivot = bands[0][column]
            let below = (1..<4).map { bands[$0][column] }
            for offset in 1..<4 where column + offset < count {
                let factor = below[offset - 1] / pivot
                for other in offset..<4 where column + other < count {
                    bands[other - offset][column + offset] -= factor * below[other - 1]
                }
                bands[offset][column] = factor
                xs[column + offset] -= factor * xs[column]
                ys[column + offset] -= factor * ys[column]
            }
        }
        for row in (0..<count).reversed() {
            xs[row] /= bands[0][row]
            ys[row] /= bands[0][row]
            for offset in 1..<4 where row + offset < count {
                xs[row] -= bands[offset][row] * xs[row + offset]
                ys[row] -= bands[offset][row] * ys[row + offset]
            }
        }
        var curve = zip(xs, ys).map { CGPoint(x: origin.x + $0, y: origin.y + $1) }
        curve[0] = points[0]
        curve[count - 1] = points[count - 1]
        return curve
    }

    private static func length(of line: [CGPoint]) -> CGFloat {
        zip(line, line.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
    }

    /// The angle by which the way from `start` over `middle` to `end` turns, from 0 to π.
    private static func turn(_ start: CGPoint, _ middle: CGPoint, _ end: CGPoint) -> CGFloat {
        let first = CGVector(dx: middle.x - start.x, dy: middle.y - start.y)
        let second = CGVector(dx: end.x - middle.x, dy: end.y - middle.y)
        return abs(atan2(first.dx * second.dy - first.dy * second.dx, first.dx * second.dx + first.dy * second.dy))
    }
}
