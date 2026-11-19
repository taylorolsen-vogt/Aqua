import XCTest

final class TankSeedTests: XCTestCase {
    private let walls = SIMD2<Float>(192, 417)

    func testCodeRoundTrips() {
        let eco = Ecosystem(walls: walls, seed: 5)
        let seed = TankSeed(from: eco)
        XCTAssertEqual(seed.genomes.count, 8)
        let code = seed.code()
        XCTAssertTrue(code.hasPrefix(TankSeed.prefix))
        XCTAssertEqual(TankSeed(code: "  " + code + "\n"), seed)
        print("code length for 8 swimmers:", code.count)
    }

    func testBadCodesAreRefused() {
        XCTAssertNil(TankSeed(code: ""))
        XCTAssertNil(TankSeed(code: "hello"))
        XCTAssertNil(TankSeed(code: TankSeed.prefix + "not base64!!"))
        XCTAssertNil(TankSeed(code: TankSeed.prefix + Data([1, 2, 3]).base64EncodedString()))
    }

    func testNewTankStartsFromTheSameSwimmers() {
        let a = Ecosystem(walls: walls, seed: 7)
        let seed = TankSeed(code: TankSeed(from: a).code())!
        let b = Ecosystem(walls: walls, seed: seed, rngSeed: 3)
        XCTAssertEqual(b.lives.count, a.lives.count)
        XCTAssertEqual(b.lives.map { b.record[$0.id]!.genome }, TankSeed(from: a).genomes)
    }
}

final class GuestTests: XCTestCase {
    func testGuestsJoinBesideTheResidents() {
        var eco = Ecosystem(walls: SIMD2<Float>(192, 417), seed: 2)
        let before = eco.lives.count
        var friend = Genome.founder; friend.hunter = 0
        let ids = eco.addGuests([friend, friend])
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(eco.lives.count, before + 2)
        XCTAssertTrue(ids.allSatisfy { eco.record[$0]?.parent == nil })
    }

    func testGuestLinesAreNamedOnTheTree() {
        let saved = LineageNames.store
        LineageNames.store = UserDefaults(suiteName: "guest-test")!
        LineageNames.store.removePersistentDomain(forName: "guest-test")
        defer { LineageNames.store = saved }
        var eco = Ecosystem(walls: SIMD2<Float>(192, 417), seed: 3)
        var friend = Genome.founder; friend.hunter = 0
        let ids = eco.addGuests([friend])
        for id in ids { LineageNames.set("Guest", forFounder: id) }
        let tree = FamilyTree(record: eco.record)
        XCTAssertEqual(tree.lineage(ofFounder: ids[0])?.name, "Guest")
    }
}
