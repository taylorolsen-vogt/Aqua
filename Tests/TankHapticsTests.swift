import XCTest

final class TankHapticsTests: XCTestCase {
    func testNothingHappeningIsQuiet() {
        var p = HapticPolicy()
        XCTAssertNil(p.tap(bite: false, birth: false, at: 0))
    }
    func testBiteAndBirthTap() {
        var p = HapticPolicy()
        XCTAssertEqual(p.tap(bite: false, birth: true, at: 0), .birth)
        XCTAssertEqual(p.tap(bite: true, birth: false, at: 10), .bite)
    }
    func testRationing() {
        var p = HapticPolicy()
        XCTAssertEqual(p.tap(bite: true, birth: false, at: 0), .bite)
        XCTAssertNil(p.tap(bite: true, birth: false, at: 1))     // too soon after a bite
        XCTAssertNil(p.tap(bite: false, birth: true, at: 1.5))
        XCTAssertEqual(p.tap(bite: false, birth: true, at: 2.5), .birth)
        XCTAssertEqual(p.tap(bite: true, birth: false, at: 3), .bite) // bite cuts in on a birth
    }
}
