import XCTest

final class LineMapTests: XCTestCase {
    let walls = SIMD2<Float>(120, 200)

    func testPlainWords() {
        var m = LineMap()
        // Line 1 lives near the surface on the right; line 2 sits on the floor by the heater.
        for _ in 0..<50 { m.add(founder: 1, at: SIMD2(110, 10), walls: walls, seconds: 1) }
        for _ in 0..<5 { m.add(founder: 1, at: SIMD2(60, 120), walls: walls, seconds: 1) }
        for _ in 0..<40 { m.add(founder: 2, at: SIMD2(36, 195), walls: walls, seconds: 1) }
        // Line 5 sits on the floor at the far right, away from the heater.
        for _ in 0..<40 { m.add(founder: 5, at: SIMD2(110, 195), walls: walls, seconds: 1) }
        // Line 3 spreads evenly everywhere.
        for x in stride(from: Float(10), to: 120, by: 40) {
            for y in stride(from: Float(20), to: 200, by: 50) { m.add(founder: 3, at: SIMD2(x, y), walls: walls, seconds: 1) }
        }
        XCTAssertEqual(m.describe(founder: 1), "near the surface, on the right")
        XCTAssertEqual(m.describe(founder: 2), "on the floor, by the heater")
        XCTAssertEqual(m.describe(founder: 3), "all over the tank")
        XCTAssertEqual(m.describe(founder: 5), "on the floor, on the right")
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

    func testMapIsSavedWithTheTank() throws {
        var eco = Ecosystem(walls: SIMD2(160, 120), seed: 5)
        _ = eco.catchUp(seconds: 30)
        let f = try XCTUnwrap(eco.lives.first.flatMap { eco.founder(of: $0.id) })
        let data = try JSONEncoder().encode(eco.saved())
        let back = try XCTUnwrap(Ecosystem(restoring: try JSONDecoder().decode(SavedTank.self, from: data)))
        XCTAssertEqual(try XCTUnwrap(back.lineMap.shares(founder: f)), try XCTUnwrap(eco.lineMap.shares(founder: f)))
        XCTAssertEqual(back.lineMap.describe(founder: f), eco.lineMap.describe(founder: f))
        // A save from before the map was kept still opens, with an empty map.
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old.removeValue(forKey: "lineMap")
        let oldBack = try XCTUnwrap(Ecosystem(restoring: try JSONDecoder().decode(SavedTank.self, from: JSONSerialization.data(withJSONObject: old))))
        XCTAssertNil(oldBack.lineMap.describe(founder: f))
    }

    func testHeaterCellsAreWhereTheHeaterWanders() {
        // The heater's centre sways between 22% and 38% of the width: the left and middle floor cells.
        XCTAssertEqual(LineMap.heaterCells, [9, 10])
        for t in stride(from: Float(0), to: 30, by: 0.5) {
            let x = 120 * (LineMap.heaterCentre + LineMap.heaterSway * sin(t * 0.21))
            XCTAssertTrue(LineMap.heaterCells.contains(LineMap.cell(of: SIMD2(x, 196), walls: walls)))
        }
    }

    func testHeaterMeansWhereTheHeaterGoes() throws {
        var m = LineMap()
        // The heater's warm spot only ever covers 18% to 42% of the width.
        XCTAssertEqual(LineMap.heaterStrip.lowerBound, 0.18, accuracy: 1e-5)
        XCTAssertEqual(LineMap.heaterStrip.upperBound, 0.42, accuracy: 1e-5)
        // Line 1 lives in the far-left floor corner: inside the heater's floor cell, but never under the heater.
        for _ in 0..<40 { m.add(founder: 1, at: SIMD2(4, 195), walls: walls, seconds: 1) }
        XCTAssertEqual(m.describe(founder: 1), "on the floor, on the left")
        // Line 2 sits on the floor in the middle cell, past the heater's reach.
        for _ in 0..<40 { m.add(founder: 2, at: SIMD2(70, 195), walls: walls, seconds: 1) }
        XCTAssertEqual(m.describe(founder: 2), "on the floor, in the middle")
        // Line 3 follows the heater as it sways.
        for t in stride(from: Float(0), to: 40, by: 1) {
            let x = 120 * (LineMap.heaterCentre + LineMap.heaterSway * sin(t * 0.21))
            m.add(founder: 3, at: SIMD2(x, 195), walls: walls, seconds: 1)
        }
        XCTAssertEqual(m.describe(founder: 3), "on the floor, by the heater")
        // The heater time is saved with the map.
        let back = try JSONDecoder().decode(LineMap.self, from: JSONEncoder().encode(m))
        XCTAssertEqual(back.describe(founder: 3), "on the floor, by the heater")
        XCTAssertEqual(back.describe(founder: 1), "on the floor, on the left")
        // A map saved before heater time was kept doesn't guess: no "by the heater" until it's seen there.
        let old = #"{"time": {"3": [0,0,0, 0,0,0, 0,0,0, 0,40,0]}}"#
        let oldMap = try JSONDecoder().decode(LineMap.self, from: Data(old.utf8))
        XCTAssertEqual(oldMap.describe(founder: 3), "on the floor, in the middle")
    }

    func testDamagedSaveDropsBadLines() throws {
        let json = #"{"time": {"1": [0.5, 0.5], "2": [1,0,0, 0,0,0, 0,0,0, 0,0,0]}, "heaterTime": {"1": 5, "2": -1}}"#
        var m = try JSONDecoder().decode(LineMap.self, from: Data(json.utf8))
        XCTAssertNil(m.shares(founder: 1))
        XCTAssertEqual(m.describe(founder: 2), "near the surface, on the left")
        // Line 1 starts over cleanly instead of crashing when it is seen again.
        m.add(founder: 1, at: SIMD2(110, 195), walls: walls, seconds: 1)
        XCTAssertEqual(m.shares(founder: 1)?.count, 12)
        // Heater time for a dropped line, or a bad value, is dropped too.
        XCTAssertNil(m.heaterTime[2])
        XCTAssertNil(m.heaterTime[1])
    }
}
