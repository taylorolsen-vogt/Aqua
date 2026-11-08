import XCTest

final class FamilyTreeTests: XCTestCase {
    private func rec(_ id: Int, _ parent: Int?, _ gen: Int, died: Float? = nil) -> LifeRecord {
        var r = LifeRecord(id: id, parent: parent, generation: gen, genome: .founder, born: Float(id))
        r.died = died
        return r
    }

    func testLineagesCountAndExtinction() {
        let list = [rec(1, nil, 0, died: 50), rec(2, 1, 1, died: 80), rec(3, nil, 0), rec(4, 3, 1, died: 9), rec(5, 4, 2)]
        let t = FamilyTree(record: Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }))
        XCTAssertEqual(t.lineages.count, 2)
        let a = t.lineage(ofFounder: 1)!, b = t.lineage(ofFounder: 3)!
        XCTAssertEqual(a.members, 2); XCTAssertTrue(a.isExtinct); XCTAssertEqual(a.extinctAt, 80)
        XCTAssertEqual(b.members, 3); XCTAssertEqual(b.living, 2); XCTAssertEqual(b.deepestGeneration, 2)
        XCTAssertNil(b.extinctAt)
    }

    func testDrawingOrderIsDepthFirstInBirthOrder() {
        let list = [rec(1, nil, 0), rec(2, 1, 1), rec(3, 1, 1), rec(4, 2, 2)]
        let t = FamilyTree(record: Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }))
        XCTAssertEqual(t.nodes.map(\.id), [1, 2, 4, 3])
        XCTAssertEqual(t.nodes.map(\.row), [0, 1, 2, 3])
    }

    func testNamesAreStableAndMostlyDistinct() {
        XCTAssertEqual(FamilyTree.name(forFounder: 5), FamilyTree.name(forFounder: 5))
        XCTAssertGreaterThanOrEqual(Set((1...8).map(FamilyTree.name(forFounder:))).count, 7)
    }

    func testRealTankTreeCoversEveryone() {
        var eco = Ecosystem(walls: SIMD2(192, 417), seed: 3)
        eco.runInStillWater(seconds: 120)
        let t = FamilyTree(record: eco.record)
        XCTAssertEqual(t.nodes.count, eco.record.count)
        XCTAssertEqual(t.lineages.reduce(0) { $0 + $1.living }, eco.population)
        XCTAssertEqual(t.lineages.count, eco.settings.founders)
    }
}
