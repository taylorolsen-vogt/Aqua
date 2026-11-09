import XCTest

final class SaveTests: XCTestCase {
    func testSavedTankComesBackTheSame() throws {
        var eco = Ecosystem(walls: SIMD2(160, 120), seed: 5)
        _ = eco.catchUp(seconds: 120)
        let data = try JSONEncoder().encode(eco.saved())
        let back = try XCTUnwrap(Ecosystem(restoring: try JSONDecoder().decode(SavedTank.self, from: data)))
        XCTAssertEqual(back.lives.map(\.id), eco.lives.map(\.id))
        XCTAssertEqual(back.population, eco.population)
        XCTAssertEqual(back.record.count, eco.record.count)
        XCTAssertEqual(back.time, eco.time)
        XCTAssertEqual(back.food.count, eco.food.count)
        XCTAssertEqual(back.totalNutrient, eco.totalNutrient, accuracy: 0.5)
        // And it carries on living.
        var more = back
        let summary = more.catchUp(seconds: 60)
        XCTAssertGreaterThan(summary.aliveBefore, 0)
    }
}
