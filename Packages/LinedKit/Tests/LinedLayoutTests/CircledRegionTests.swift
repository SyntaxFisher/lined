import CoreGraphics
import Testing
@testable import LinedLayout

struct CircledRegionTests {
    private let page = CGSize(width: 595, height: 842)

    private func ellipse(center: CGPoint, width: CGFloat, height: CGFloat) -> [CGPoint] {
        stride(from: 0, through: 2 * CGFloat.pi, by: 0.1).map {
            CGPoint(x: center.x + cos($0) * width / 2, y: center.y + sin($0) * height / 2)
        }
    }

    @Test func holdsTheCircleWithRoomAroundIt() throws {
        let region = try #require(CircledRegion.bounds(of: ellipse(center: CGPoint(x: 300, y: 400), width: 200, height: 100), pageSize: page))
        #expect(region.contains(CGRect(x: 201, y: 351, width: 198, height: 98)))
        #expect(region.width < 220 && region.height < 120)
    }

    @Test func anUnderlineShowsWhatIsAboveIt() throws {
        let region = try #require(CircledRegion.bounds(of: [CGPoint(x: 100, y: 200), CGPoint(x: 220, y: 201)], pageSize: page))
        #expect(region.minY <= 175)
        #expect(region.height >= 56)
    }

    @Test func staysOnThePage() throws {
        let region = try #require(CircledRegion.bounds(of: ellipse(center: CGPoint(x: 10, y: 5), width: 100, height: 100), pageSize: page))
        #expect(CGRect(origin: .zero, size: page).contains(region))
    }

    @Test func aTapOrACircleBesideThePageIsNone() {
        #expect(CircledRegion.bounds(of: [], pageSize: page) == nil)
        #expect(CircledRegion.bounds(of: [CGPoint(x: 100, y: 100), CGPoint(x: 103, y: 102)], pageSize: page) == nil)
        #expect(CircledRegion.bounds(of: ellipse(center: CGPoint(x: 800, y: 400), width: 100, height: 100), pageSize: page) == nil)
    }
}
