import XCTest
import simd

final class TrailLogTests: XCTestCase {
    func testNotesOnlyEveryInterval() {
        var log = TrailLog()
        for t in stride(from: Float(0), through: 59, by: 1) { log.note(time: t, heads: [(1, SIMD2(t, 0))]) }
        XCTAssertEqual(log.marks.count, 3)   // 0, 20, 40
        XCTAssertEqual(log.path(of: 1, now: 59, seconds: 100), [SIMD2(0, 0), SIMD2(20, 0), SIMD2(40, 0)])
    }
    func testForgetsOldMarksAndWindowsPaths() {
        var log = TrailLog(); log.keepFor = 100
        for t in stride(from: Float(0), through: 400, by: 20) { log.note(time: t, heads: [(7, SIMD2(t, t))]) }
        XCTAssertLessThanOrEqual(log.marks.count, 6)
        XCTAssertEqual(log.path(of: 7, now: 400, seconds: 40).count, 3)
        XCTAssertEqual(log.swimmers(now: 400, seconds: 40), [7])
        XCTAssertTrue(log.path(of: 99, now: 400, seconds: 40).isEmpty)
    }
}
