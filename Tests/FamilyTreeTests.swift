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

    func testLineLastedUntilExtinctionOrNow() {
        let list = [rec(1, nil, 0, died: 50), rec(2, 1, 1, died: 80), rec(3, nil, 0), rec(4, 3, 1, died: 9)]
        let t = FamilyTree(record: Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }))
        XCTAssertEqual(t.lineage(ofFounder: 1)!.lasted(now: 500), 79)   // born at 1, last died at 80
        XCTAssertEqual(t.lineage(ofFounder: 3)!.lasted(now: 500), 497)  // born at 3, still alive
    }

    func testTreeAsOfAnEarlierTime() {
        let list = [rec(1, nil, 0, died: 50), rec(2, 1, 1, died: 80), rec(3, nil, 0), rec(4, 3, 1, died: 9), rec(5, 4, 2)]
        let t = FamilyTree(record: Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }))
        let early = t.asOf(3)   // only 1, 2, 3 are born; all alive then
        XCTAssertEqual(early.nodes.count, 3)
        XCTAssertEqual(early.lineages.reduce(0) { $0 + $1.living }, 3)
        let mid = t.asOf(10)    // 4 born at 4 and died at 9: gone; 5 born at 5 alive
        XCTAssertEqual(mid.nodes.count, 5)
        XCTAssertEqual(mid.nodes.filter(\.alive).count, 4)  // 1, 2, 3, 5 (4 died at 9)
    }

    func testFamilyOfOneSwimmer() {
        // 1 → 2 (dead), 4; 2 → 5; 4 → 6 (dead). 3 is an unrelated founder.
        let list = [rec(1, nil, 0), rec(2, 1, 1, died: 20), rec(3, nil, 0), rec(4, 1, 1), rec(5, 2, 2), rec(6, 4, 2, died: 30)]
        let t = FamilyTree(record: Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }))
        let f = t.family(of: 1)!
        XCTAssertEqual(f.children, [2, 4])
        XCTAssertEqual(f.livingChildren, 1)
        XCTAssertEqual(f.descendants, 4)
        XCTAssertEqual(f.livingDescendants, 2)   // 4 and 5
        XCTAssertEqual(t.family(of: 3), FamilyTree.Family())
        XCTAssertNil(t.family(of: 99))
        let line = t.onlyLine(ofFounder: t.founder(of: 6)!)
        XCTAssertEqual(line.lineages.map(\.founder), [1])
        XCTAssertEqual(line.nodes.count, 5)
    }

    func testRecentHuntsNewestFirstAndSkipsUnknownHunters() {
        var a = rec(2, 1, 1, died: 30); a.cause = .eaten; a.killer = 1
        var b = rec(3, 1, 1, died: 40); b.cause = .eaten; b.killer = 1
        var c = rec(4, 1, 1, died: 50); c.cause = .eaten          // older save: no hunter noted
        var d = rec(5, 1, 1, died: 60); d.cause = .starved
        let list = [rec(1, nil, 0), a, b, c, d]
        let t = FamilyTree(record: Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }))
        XCTAssertEqual(t.recentHunts(), [.init(prey: 3, hunter: 1, at: 40), .init(prey: 2, hunter: 1, at: 30)])
        XCTAssertEqual(t.recentHunts(limit: 1).count, 1)
    }

    func testArrivalFatesCountHowNewcomersEnded() {
        var a = rec(10, nil, 0, died: 70); a.cause = .starved      // arrived at 10, lived 60
        var b = rec(20, nil, 0, died: 30); b.cause = .eaten        // lived 10
        var c = rec(30, nil, 0, died: 130); c.cause = .starved     // lived 100
        let list = [rec(0, nil, 0, died: 5), a, b, c, rec(40, nil, 0), rec(41, 40, 1, died: 50)]
        let t = FamilyTree(record: Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }))
        let f = t.arrivalFates()   // the founder born at 0 is a starter, not an arrival
        XCTAssertEqual(f, .init(starved: 2, eaten: 1, oldAge: 0, alive: 1, bred: 1, medianLived: 60))
    }

    func testChildFatesSplitByWhereTheLineBegan() {
        var k1 = rec(2, 0, 1, died: 40); k1.cause = .starved       // child in a starting line
        var g1 = rec(3, 2, 2, died: 100); g1.cause = .eaten        // grandchild, same line
        var k2 = rec(11, 10, 1, died: 30); k2.cause = .oldAge      // child of an arrival
        let list = [rec(0, nil, 0), k1, g1, rec(10, nil, 20), k2, rec(12, 10, 1)]
        let t = FamilyTree(record: Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }))
        XCTAssertEqual(t.childFates(fromStart: true).starved, 1)
        XCTAssertEqual(t.childFates(fromStart: true).eaten, 1)
        let a = t.childFates(fromStart: false)
        XCTAssertEqual(a.oldAge, 1)
        XCTAssertEqual(a.alive, 1)
    }

    func testDepthSummaryMeasuresLinesInGenerations() {
        let list = [rec(1, nil, 0, died: 9), rec(2, nil, 0, died: 9), rec(3, 2, 1, died: 9), rec(4, 3, 2, died: 9),
                    rec(5, nil, 0), rec(6, 5, 1), rec(7, 6, 2), rec(8, 7, 3)]
        let t = FamilyTree(record: Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }))
        let d = t.depthSummary()
        XCTAssertEqual(d, .init(lines: 3, extinct: 2, median: 2, deepest: 2, aliveDepth: 3, shallow: 1))
    }

    func testBodiesByLastingSplitsDeepLinesFromBriefOnes() {
        var deepGenome = Genome.founder; deepGenome.frequency = 2
        var briefGenome = Genome.founder; briefGenome.frequency = 1
        var list: [LifeRecord] = []
        for i in 0..<4 {   // one line four generations deep
            list.append(LifeRecord(id: 1 + i, parent: i == 0 ? nil : i, generation: i, genome: deepGenome, born: Float(1 + i)))
        }
        list.append(LifeRecord(id: 10, parent: nil, generation: 0, genome: briefGenome, born: 10))
        let t = FamilyTree(record: Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }))
        let r = t.bodiesByLasting(minDepth: 3)
        XCTAssertEqual(r.lasting.creatures, 4)
        XCTAssertEqual(r.brief.creatures, 1)
        XCTAssertEqual(r.lasting.beat, 2, accuracy: 0.001)
        XCTAssertEqual(r.brief.beat, 1, accuracy: 0.001)
    }

    func testSelectionBySeasonComparesStarvedWithParents() {
        var wide = Genome.founder; wide.halfWidth = wide.halfWidth.map { _ in 2 }
        var slim = Genome.founder; slim.halfWidth = slim.halfWidth.map { _ in 1 }
        var list = [
            LifeRecord(id: 1, parent: nil, generation: 0, genome: slim, born: 0),   // slim parent
            LifeRecord(id: 2, parent: 1, generation: 1, genome: slim, born: 150),   // born in winter
            LifeRecord(id: 3, parent: 1, generation: 1, genome: slim, born: 160),   // born in winter
            LifeRecord(id: 4, parent: nil, generation: 0, genome: wide, born: 0),
        ]
        list[3].died = 170; list[3].cause = .starved   // the wide one starves in winter
        let t = FamilyTree(record: Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }))
        let s = t.selectionBySeason { $0 >= 100 ? "winter" : "summer" }
        XCTAssertEqual(s.map(\.season), ["winter"])
        XCTAssertEqual(s[0].starved, 1)
        XCTAssertEqual(s[0].births, 2)
        XCTAssertEqual(s[0].starvedWidth, 2, accuracy: 1e-5)
        XCTAssertEqual(s[0].parentWidth, 1, accuracy: 1e-5)
        XCTAssertEqual(s[0].gap, -1, accuracy: 1e-5)
    }

    func testStoryOfOneSwimmer() {
        var hunter = LifeRecord(id: 10, parent: 1, generation: 1, genome: .founder, born: 100)
        hunter.eaten = 5; hunter.died = 400; hunter.cause = .oldAge; hunter.firstMeal = 130
        var prey = LifeRecord(id: 20, parent: 2, generation: 1, genome: .founder, born: 150)
        prey.died = 250; prey.cause = .eaten; prey.killer = 10
        let kid = LifeRecord(id: 11, parent: 10, generation: 2, genome: .founder, born: 160)
        let list = [rec(1, nil, 0), rec(2, nil, 0), hunter, prey, kid]
        let t = FamilyTree(record: Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }))
        let s = t.story(of: 10, now: 1000)!
        XCTAssertEqual(s.map(\.age), [0, 30, 60, 150, 300])
        XCTAssertEqual(s[0].text, "Born to #1")
        XCTAssertEqual(s[1].text, "First meal: algae")
        XCTAssertEqual(s[2].text, "Had a child, #11")
        XCTAssertEqual(s[3].text, "Ate #20 of the \(FamilyTree.displayName(forFounder: 2)) line")
        XCTAssertEqual(s[4].text, "Died of old age · ate 4 algae")   // 5 meals, one of them #20
        // The prey's story ends with who ate it; a living child's says it's still swimming.
        XCTAssertTrue(t.story(of: 20, now: 1000)!.last!.text.hasPrefix("Eaten by #10 of the"))
        XCTAssertEqual(t.story(of: 11, now: 1000)!.last, .init(age: 840, text: "Still swimming"))
        XCTAssertTrue(t.story(of: 1, now: 1000)![0].text.hasPrefix("Arrived as a founder of the"))
        XCTAssertNil(t.story(of: 99, now: 0))
        XCTAssertEqual(FamilyTree.storyAge(65), "1:05")
        XCTAssertEqual(FamilyTree.storyAge(7500), "2 h 05")
    }

    func testLongStoryKeepsFirstAndLast() {
        var list = [rec(1, nil, 0)]
        for i in 0..<20 { list.append(LifeRecord(id: 100 + i, parent: 1, generation: 1, genome: .founder, born: Float(10 + i))) }
        let t = FamilyTree(record: Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }))
        let s = t.story(of: 1, now: 100, maxLines: 8)!
        XCTAssertEqual(s.count, 8)
        XCTAssertEqual(s[1].text, "Had a child, #100")
        XCTAssertEqual(s[4].text, "… 15 more")
        XCTAssertEqual(s[6].text, "Had a child, #119")
        XCTAssertEqual(s[7].text, "Still swimming")
    }

    func testCensusCountsWhoWasSwimming() {
        let list = [rec(1, nil, 0, died: 50), rec(2, 1, 1), rec(3, nil, 0, died: 9)]
        let t = FamilyTree(record: Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }))
        XCTAssertEqual(t.census(at: 20).alive, 2)
        XCTAssertEqual(t.census(at: 60).alive, 1)
        XCTAssertEqual(t.census(at: 3).alive, 3)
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

    func testLongLivedTankTreeStaysConsistent() {
        var noHunt = Ecosystem.Settings(); noHunt.huntAt = 2   // these tests are about the tree, not hunting
        var eco = Ecosystem(walls: SIMD2(192, 417), settings: noHunt, seed: 5)
        eco.runInStillWater(seconds: 3 * 3600)
        let t = FamilyTree(record: eco.record)
        XCTAssertGreaterThan(t.nodes.count, 100)
        XCTAssertEqual(t.nodes.count, eco.record.count)
        XCTAssertEqual(t.lineages.reduce(0) { $0 + $1.members }, t.nodes.count)
        XCTAssertEqual(t.lineages.reduce(0) { $0 + $1.living }, eco.population)
        // Every child is drawn one column right of its parent, and rows are unique.
        let gen = Dictionary(uniqueKeysWithValues: t.nodes.map { ($0.id, $0.generation) })
        for n in t.nodes { if let p = n.parent { XCTAssertEqual(gen[p], n.generation - 1) } }
        XCTAssertEqual(Set(t.nodes.map(\.row)).count, t.nodes.count)
        XCTAssertTrue(t.lineages.allSatisfy { $0.isExtinct == ($0.extinctAt != nil) })
        print("long tree: \(t.nodes.count) creatures, \(t.lineages.filter { !$0.isExtinct }.count) of \(t.lineages.count) lines alive, deepest gen \(t.lineages.map(\.deepestGeneration).max() ?? 0)")
    }
}

extension FamilyTreeTests {
    /// Colour is only paint; pale means hungry. So over a long run, a creature's hue should say
    /// little about how long it lives (apart from families inheriting brains and colour together).
    func testHueDoesNotDecideLifespan() {
        var noHunt = Ecosystem.Settings(); noHunt.huntAt = 2
        var eco = Ecosystem(walls: SIMD2(192, 417), settings: noHunt, seed: 9)
        eco.runInStillWater(seconds: 2 * 3600)
        let done = eco.record.values.filter { $0.died != nil }
        XCTAssertGreaterThan(done.count, 100)
        let xs = done.map { Double($0.genome.hue) }, ys = done.map { Double($0.died! - $0.born) }
        let n = Double(done.count), mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
        var sxy = 0.0, sxx = 0.0, syy = 0.0
        for i in xs.indices { sxy += (xs[i] - mx) * (ys[i] - my); sxx += (xs[i] - mx) * (xs[i] - mx); syy += (ys[i] - my) * (ys[i] - my) }
        let r = sxy / max(1e-9, (sxx * syy).squareRoot())
        print("hue vs lifespan over \(done.count) deaths: r = \(r)")
        XCTAssertLessThan(abs(r), 0.5)
    }

    func testHistoryCountsWhoWasAliveAtEachMoment() {
        let list = [rec(1, nil, 0, died: 6), rec(2, 1, 1), rec(3, 1, 1, died: 100)]
        let t = FamilyTree(record: Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }))
        let h = t.history(now: 10, steps: 11)
        XCTAssertEqual(h.count, 11)
        XCTAssertEqual(h[0].alive, 0)       // nobody yet at time 0 (born at their id)
        XCTAssertEqual(h[1].alive, 1)       // creature 1
        XCTAssertEqual(h[3].alive, 3)       // all three
        XCTAssertEqual(h[10].alive, 2)      // creature 1 has died
    }
}

final class LineageNamesTests: XCTestCase {
    func testRenameShowsOnTreeAndEmptyRestores() {
        let saved = LineageNames.store
        defer { LineageNames.store = saved }
        LineageNames.store = UserDefaults(suiteName: "lineage-names-test")!
        LineageNames.store.removePersistentDomain(forName: "lineage-names-test")
        let original = FamilyTree.displayName(forFounder: 5)
        XCTAssertEqual(original, FamilyTree.name(forFounder: 5))
        LineageNames.set("  Old Blue  ", forFounder: 5)
        XCTAssertEqual(FamilyTree.displayName(forFounder: 5), "Old Blue")
        XCTAssertEqual(FamilyTree.displayName(forFounder: 6), FamilyTree.name(forFounder: 6))
        LineageNames.set("", forFounder: 5)
        XCTAssertEqual(FamilyTree.displayName(forFounder: 5), original)
    }
}

final class TreeScrollAnchorTests: XCTestCase {
    /// The tree opens with the followed swimmer at (40%, 45%) of the window.
    func testAnchorPutsPickedSwimmerInView() {
        let content = CGSize(width: 1000, height: 3000), view = CGSize(width: 400, height: 800)
        let p = CGPoint(x: 600, y: 2000)
        let a = FamilyTree.scrollAnchor(for: p, content: content, view: view)
        // Shown offset = anchor × (content − view); the swimmer lands at p − offset on screen.
        let onScreen = CGPoint(x: p.x - a.x * (content.width - view.width), y: p.y - a.y * (content.height - view.height))
        XCTAssertEqual(onScreen.x, 160, accuracy: 0.5)
        XCTAssertEqual(onScreen.y, 360, accuracy: 0.5)
        // Near an edge it clamps; with nothing picked, or content smaller than the window, it starts top-left.
        XCTAssertEqual(FamilyTree.scrollAnchor(for: CGPoint(x: 5, y: 5), content: content, view: view), CGPoint.zero)
        XCTAssertEqual(FamilyTree.scrollAnchor(for: nil, content: content, view: view), CGPoint.zero)
        XCTAssertEqual(FamilyTree.scrollAnchor(for: p, content: CGSize(width: 300, height: 300), view: view), CGPoint.zero)
    }
}
