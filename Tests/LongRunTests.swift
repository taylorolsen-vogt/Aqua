import XCTest

final class LongRunTests: XCTestCase {
    func testShortLongRunReportsTraits() {
        var eco = Ecosystem(walls: SIMD2(192, 417), seed: 4)
        let s = eco.longRun(hours: 0.5, sampleHours: 0.25)
        XCTAssertGreaterThanOrEqual(s.count, 2)
        XCTAssertEqual(s.first?.distanceFromFounder ?? 1, s.first?.distanceFromFounder ?? 0)
        XCTAssertTrue(s.allSatisfy { $0.population > 0 && $0.frequency > 0.4 })
    }

    /// The report. AQUA_HOURS=24 TEST_RUNNER_AQUA_EXPERIMENT=1 … (30 sim. days = 720 h, ~4 h of real time).
    func testLongRunReport() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AQUA_EXPERIMENT"] != nil, "set AQUA_EXPERIMENT=1 to run")
        let hours = Float(env["AQUA_HOURS"] ?? "12") ?? 12
        var eco = Ecosystem(walls: SIMD2(192, 417), seed: UInt64(env["AQUA_SEED"] ?? "11") ?? 11)
        let samples = eco.longRun(hours: hours, sampleHours: Float(env["AQUA_SAMPLE"] ?? "") ?? max(1, hours / 12)) { s in
            print("LONGRUN " + s.row); fflush(stdout)   // rows appear as the run goes, so a long run can be watched
        }
        XCTAssertFalse(samples.isEmpty)
        print("LONGRUN ended at \(eco.time / 3600) h of \(hours), alive \(eco.population), nutrient \(eco.totalNutrient) of \(eco.settings.totalNutrient)")
        XCTAssertGreaterThan(eco.population, 0)
    }
}
