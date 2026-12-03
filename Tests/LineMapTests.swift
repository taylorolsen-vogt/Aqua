import XCTest

final class LineMapTests: XCTestCase {
    let walls = SIMD2<Float>(120, 200)

    func testPlainWords() {
        var m = LineMap()
        // Line 1 lives near the surface on the right; line 2 sits on the floor by the heater.
        for _ in 0..<50 { m.add(founder: 1, at: SIMD2(110, 10), walls: walls, seconds: 1) }
        for _ in 0..<5 { m.add(founder: 1, at: SIMD2(60, 120), walls: walls, seconds: 1) }
        for _ in 0..<40 { m.add(founder: 2, at: SIMD2(50, 195), walls: walls, seconds: 1) }
        // Line 3 spreads evenly everywhere.
        for x in stride(from: Float(10), to: 120, by: 40) {
            for y in stride(from: Float(20), to: 200, by: 50) { m.add(founder: 3, at: SIMD2(x, y), walls: walls, seconds: 1) }
        }
        XCTAssertEqual(m.describe(founder: 1), "near the surface, on the right")
        XCTAssertEqual(m.describe(founder: 2), "on the floor, by the heater")
        XCTAssertEqual(m.describe(founder: 3), "all over the tank")
        XCTAssertNil(m.describe(founder: 4))
        XCTAssertEqual(m.shares(founder: 1)?.reduce(0, +) ?? 0, 1, accuracy: 1e-5)
    }

    func testTankFillsTheMap() {
        var eco = Ecosystem(walls: SIMD2(160, 240))
        eco.runInStillWater(seconds: 5)
        let founders = Set(eco.lives.compactMap { eco.founder(of: $0.id) })
        XCTAssertFalse(founders.isEmpty)
        for f in founders {
            XCTAssertNotNil(eco.lineMap.describe(founder: f))
            // Five seconds, sampled once a second, for every living member.
            XCTAssertGreaterThan(eco.lineMap.shares(founder: f)?.count ?? 0, 0)
        }
    }
}
