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

    /// New codes carry version 2, so the app from before the swimmers could feel each other
    /// (which only reads "aqua-tank:1:") turns them away instead of crashing on the bigger brains.
    func testNewCodesCarryVersionTwo() {
        XCTAssertTrue(TankSeed(from: Ecosystem(walls: walls, seed: 5)).code().hasPrefix("aqua-tank:2:"))
    }

    /// A code shared before then (98 brain weights, "aqua-tank:1:") still opens, brains upgraded.
    func testOldCodesStillOpen() throws {
        let seed = TankSeed(from: Ecosystem(walls: walls, seed: 5))
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(seed)) as! [String: Any]
        var genomes = json["genomes"] as! [[String: Any]]
        for i in genomes.indices { genomes[i]["brain"] = Array((genomes[i]["brain"] as! [Any]).prefix(98)) }
        json["genomes"] = genomes
        let old = try JSONSerialization.data(withJSONObject: json)
        let packed = try (old as NSData).compressed(using: .lzfse) as Data
        let opened = try XCTUnwrap(TankSeed(code: TankSeed.oldPrefix + packed.base64EncodedString()))
        XCTAssertEqual(opened.genomes.count, seed.genomes.count)
        XCTAssertTrue(opened.genomes.allSatisfy { $0.brain.count == Brain.weightCount })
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
