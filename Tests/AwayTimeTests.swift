import XCTest

final class AwayTimeTests: XCTestCase {
    func testCatchUpCountsMatchTheRecord() {
        var eco = Ecosystem(walls: SIMD2(192, 417), seed: 4)
        let summary = eco.catchUp(seconds: 1800)
        XCTAssertEqual(summary.seconds, 1800)
        XCTAssertEqual(summary.aliveAfter, eco.population)
        XCTAssertEqual(summary.aliveBefore + summary.born - summary.died, summary.aliveAfter)
        XCTAssertEqual(summary.died, eco.record.values.filter { $0.died != nil }.count)
        XCTAssertGreaterThan(summary.born, 0)
        XCTAssertEqual(eco.time, 1800, accuracy: 5)
    }

    func testCatchUpIsCapped() {
        var eco = Ecosystem(walls: SIMD2(192, 417), seed: 4)
        XCTAssertEqual(eco.catchUp(seconds: 100_000, maxSeconds: 120).seconds, 120)
        XCTAssertEqual(eco.catchUp(seconds: -5).seconds, 0)
    }

    func testSummaryText() {
        var s = AwaySummary(seconds: 7200)
        s.born = 5; s.starved = 3; s.diedOfOldAge = 1; s.aliveBefore = 8; s.aliveAfter = 9
        s.generationBefore = 2; s.generationAfter = 4
        XCTAssertEqual(s.text, "In 2.0 hours away: 5 born, 4 died (3 starved, 1 of old age). 9 alive now, up from 8. Now generation 4.")
        s.aliveAfter = 0
        XCTAssertTrue(s.text.contains("last creature died"))
    }

    func testHighlightsNameTheLines() {
        var s = AwaySummary(seconds: 600)
        s.aliveAfter = 5
        s.dominantLine = 3; s.oldestLine = 1; s.firstHunterLine = 3; s.huntersBorn = 2
        s.nameOf = { "Line\($0)" }
        XCTAssertEqual(s.highlights, ["Biggest family now: Line3.", "Oldest line still alive: Line1.", "First hunter born in Line3 (2 in all)."])
        s.mostEatenLine = 2; s.mostEatenCount = 4
        XCTAssertEqual(s.highlights.last, "Hardest hit by hunters: Line2 (4 eaten).")
        s.aliveAfter = 0
        XCTAssertTrue(s.highlights.isEmpty)
    }

    func testTheAwayNoteSaysWhatBecameOfYourSwimmer() throws {
        var eco = Ecosystem(walls: SIMD2(160, 120), seed: 5)
        _ = eco.catchUp(seconds: 60)
        let id = try XCTUnwrap(eco.lives.first?.id)
        let before = try XCTUnwrap(eco.record[id]).children
        XCTAssertEqual(eco.whileAway(of: id, childrenBefore: before), "Your swimmer is still here.")
        XCTAssertEqual(eco.whileAway(of: id, childrenBefore: before - 2), "Your swimmer is still here, and had 2 children.")
        XCTAssertEqual(eco.whileAway(of: id, childrenBefore: before - 1), "Your swimmer is still here, and had a child.")
        // Long enough away that it has died: the note says how.
        _ = eco.catchUp(seconds: 4 * 3600)
        if let fate = eco.fate(of: id) {
            let line = try XCTUnwrap(eco.whileAway(of: id, childrenBefore: before))
            XCTAssertTrue(line.hasPrefix("Your swimmer "))
            XCTAssertTrue(line.lowercased().contains(fate.lowercased()))
            if eco.record[id]?.cause == .eaten { XCTAssertTrue(line.hasPrefix("Your swimmer was eaten")) }
        }
        // Eaten reads as a sentence: "Your swimmer was eaten …", never "Your swimmer eaten …".
        var hunted = Ecosystem(walls: SIMD2(160, 120), seed: 5)
        _ = hunted.catchUp(seconds: 2 * 3600)
        if let eaten = hunted.record.first(where: { $0.value.cause == .eaten })?.key {
            XCTAssertTrue(try XCTUnwrap(hunted.whileAway(of: eaten, childrenBefore: 0)).hasPrefix("Your swimmer was eaten"))
        }
        var s = AwaySummary(seconds: 600)
        s.aliveAfter = 3
        s.yourSwimmer = "Your swimmer is still here."
        XCTAssertEqual(s.highlights.first, "Your swimmer is still here.")
        s.aliveAfter = 0
        XCTAssertEqual(s.highlights, ["Your swimmer is still here."])
    }
}
