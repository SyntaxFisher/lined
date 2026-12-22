import CoreGraphics
import LinedInk
import Testing

struct SplinePathTests {
    private func curves(of path: CGPath) -> [[CGPoint]] {
        var curves: [[CGPoint]] = []
        path.applyWithBlock { element in
            if element.pointee.type == .addCurveToPoint {
                curves.append((0..<3).map { element.pointee.points[$0] })
            }
        }
        return curves
    }

    @Test func runsFromTheFirstToTheLastControlPoint() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 20), CGPoint(x: 30, y: 0), CGPoint(x: 50, y: 40)]
        let path = CGPath.uniformCubicSpline(controlPoints: points)
        let curves = curves(of: path)

        #expect(curves.count == 3)
        #expect(abs(path.currentPoint.x - 50) < 1e-9 && abs(path.currentPoint.y - 40) < 1e-9)
        // Where one piece meets the next, a uniform cubic spline lies at a sixth, four sixths and a sixth.
        #expect(abs(curves[0][2].x - 70.0 / 6) < 1e-9 && abs(curves[0][2].y - 80.0 / 6) < 1e-9)
    }

    @Test func aStraightLineStaysStraight() {
        let path = CGPath.uniformCubicSpline(controlPoints: (0...4).map { CGPoint(x: Double($0) * 10, y: 5) })
        #expect(path.boundingBoxOfPath == CGRect(x: 0, y: 5, width: 40, height: 0))
    }

    @Test func aSinglePointIsADot() {
        let path = CGPath.uniformCubicSpline(controlPoints: [CGPoint(x: 3, y: 4)])
        #expect(!path.isEmpty && path.currentPoint == CGPoint(x: 3, y: 4))
        #expect(CGPath.uniformCubicSpline(controlPoints: []).isEmpty)
    }
}
