import CoreGraphics
import ScholarCore
import Testing
@testable import ScholarUI

@Suite struct PageGeometryTests {
    /// A box away from the origin, so forgetting the offset fails.
    let box = CGRect(x: 50, y: 100, width: 400, height: 600)

    @Test func uprightPagesFlipVertically() {
        let rect = PageGeometry(box: box).percentRect(from: CGRect(x: 90, y: 640, width: 200, height: 30))
        #expect(abs(rect.x - 10) < 1e-9 && abs(rect.y - 5) < 1e-9)
        #expect(abs(rect.width - 50) < 1e-9 && abs(rect.height - 5) < 1e-9)
    }

    @Test(arguments: [(0, 0.0, 100.0), (90, 0, 0), (180, 100, 0), (270, 100, 100)])
    func bottomLeftCornerFollowsTheRotation(rotation: Int, x: Double, y: Double) {
        let shown = PageGeometry(box: box, rotation: rotation).percentPoint(from: CGPoint(x: 50, y: 100))
        #expect(shown == CGPoint(x: x, y: y))
    }

    @Test(arguments: [0, 90, 180, 270, -90, 450])
    func conversionRoundTrips(rotation: Int) {
        let geometry = PageGeometry(box: box, rotation: rotation)
        let source = CGRect(x: 120, y: 222, width: 80, height: 12)
        let back = geometry.pageRect(from: geometry.percentRect(from: source))
        #expect(abs(back.minX - source.minX) < 1e-9 && abs(back.minY - source.minY) < 1e-9)
        #expect(abs(back.width - source.width) < 1e-9 && abs(back.height - source.height) < 1e-9)
    }
}
