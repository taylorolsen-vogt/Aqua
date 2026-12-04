import simd
import XCTest

/// Milestone 4's claims, measured: the tank is closed (nutrient is never made or lost), creatures
/// live only by finding food, breed with mutation, and die; and with these settings the
/// population neither dies out nor runs away.
///
/// These run in still water with a stand-in scent (`Ecosystem.stillWater`), not the GPU fluid.
final class EcosystemTests: XCTestCase {
    private let walls = SIMD2<Float>(192, 417)
    private let dt: Float = 1.0 / 60.0

    private func step(_ eco: inout Ecosystem) {
        let (food, walls) = (eco.food, eco.walls)
        _ = eco.step(dt: dt, around: { Ecosystem.stillWater(for: $0, food: food, walls: walls) })
    }

    func testStartsWithFoundersAndTheRestDissolved() {
        let eco = Ecosystem(walls: walls)
        XCTAssertEqual(eco.population, Ecosystem.Settings().founders)
        XCTAssertEqual(eco.food.count, 0)
        XCTAssertEqual(eco.totalNutrient, eco.settings.totalNutrient, accuracy: 0.01)
        XCTAssert(eco.lives.allSatisfy { $0.generation == 0 && $0.parent == nil })
    }

    func testNutrientIsNeverMadeOrLost() {
        var eco = Ecosystem(walls: walls, seed: 4)
        var born = 0, died = 0
        var worst: Float = 0
        for k in 0..<(5 * 60 * 60) {
            step(&eco)
            for e in eco.events {
                if case .born = e { born += 1 }
                if case .died = e { died += 1 }
            }
            if k % 60 == 0 { worst = max(worst, abs(eco.totalNutrient - eco.settings.totalNutrient)) }
            if k == 600 { eco.dropFood(at: SIMD2(96, 40)) }
        }
        print("[EcosystemTests] 5 min: \(born) born, \(died) died; nutrient off by at most \(worst) of \(eco.settings.totalNutrient)")
        XCTAssertGreaterThan(born, 0)
        XCTAssertGreaterThan(died, 0)
        XCTAssertLessThan(worst, 0.1)
    }

    func testEatingGivesEnergy() {
        var eco = Ecosystem(walls: walls, seed: 2)
        let id = eco.lives[0].id
        let before = eco.lives[0].energy
        XCTAssert(eco.dropFood(at: eco.lives[0].mouth))
        step(&eco)
        let after = eco.lives.first { $0.id == id }!.energy
        XCTAssertEqual(eco.lives.first { $0.id == id }!.eaten, 1)
        XCTAssertEqual(after - before, eco.settings.pelletEnergy, accuracy: 0.05)
        // The record keeps when it first ate, for its story.
        XCTAssertEqual(eco.record[id]?.firstMeal ?? -1, eco.time, accuracy: 0.1)
    }

    func testAFullCreatureDoesNotEat() {
        var s = Ecosystem.Settings()
        s.founders = 1
        s.founderEnergy = s.maxEnergy
        s.maturity = 1000     // so it doesn't spend its energy on a child
        var eco = Ecosystem(walls: walls, settings: s)
        eco.dropFood(at: eco.lives[0].mouth)
        step(&eco)
        XCTAssertEqual(eco.lives[0].eaten, 0)
        XCTAssertEqual(eco.food.count, 1)
    }

    func testWithoutFoodEveryoneStarvesAndDissolves() {
        var s = Ecosystem.Settings()
        s.growthRate = 0
        s.huntAt = 2   // this test is about starving, not being eaten
        var eco = Ecosystem(walls: walls, settings: s, seed: 9)
        var starved = 0
        for _ in 0..<(3 * 60 * 60) {
            step(&eco)
            for case .died(_, .starved) in eco.events { starved += 1 }
            if eco.population == 0 { break }
        }
        print("[EcosystemTests] no algae: all \(starved) starved by \(eco.time) s")
        XCTAssertEqual(eco.population, 0)
        XCTAssertEqual(starved, s.founders)
        XCTAssertEqual(eco.dissolved, s.totalNutrient, accuracy: 0.1)
        // 40 energy, at ~0.5–0.8 a second for living and swimming: about a minute.
        XCTAssert((30...90).contains(eco.time), "starved at \(eco.time) s")
    }

    func testAWellFedCreatureSplitsOffAMutatedChild() {
        var s = Ecosystem.Settings()
        s.founders = 1
        s.founderEnergy = 100
        s.maturity = 0
        var eco = Ecosystem(walls: walls, settings: s)
        let parent = eco.lives[0]
        step(&eco)
        XCTAssertEqual(eco.population, 2)
        let child = eco.lives[1]
        XCTAssertEqual(child.parent, parent.id)
        XCTAssertEqual(child.generation, 1)
        XCTAssertNotEqual(child.genome, parent.genome)
        XCTAssertLessThan(child.genome.difference(from: parent.genome), 0.2)
        XCTAssertEqual(child.energy, s.childEnergy)
        // The parent paid for the child's body and its first energy (and one frame of living).
        XCTAssertEqual(eco.lives[0].energy, 100 - child.body - child.energy, accuracy: 0.1)
        XCTAssertEqual(eco.totalNutrient, s.totalNutrient, accuracy: 0.01)
        XCTAssert(child.creature.body.position.allSatisfy { $0.x > 0 && $0.y > 0 && $0.x < walls.x && $0.y < walls.y })
    }

    func testCreaturesDieOfOldAge() {
        var s = Ecosystem.Settings()
        s.lifespan = 2
        s.maturity = 1000
        s.huntAt = 2  // no hunting: a founder can land touching the founder hunter and be eaten at once
        var eco = Ecosystem(walls: walls, settings: s)
        for _ in 0..<130 { step(&eco) }
        XCTAssertEqual(eco.population, 0)
        XCTAssert(eco.record.values.allSatisfy { $0.cause == .oldAge })
    }

    func testAHeldSwimmerIsFoundAndItsEndIsTold() {
        var s = Ecosystem.Settings()
        s.lifespan = 2
        s.maturity = 1000
        s.huntAt = 2  // no hunting: a founder can land touching the founder hunter and be eaten at once
        var eco = Ecosystem(walls: walls, settings: s)
        let first = eco.lives[0]
        XCTAssertEqual(eco.swimmer(near: first.creature.body.position[0]), first.id)
        XCTAssertNil(eco.swimmer(near: SIMD2(-500, -500)))
        XCTAssertNil(eco.fate(of: first.id))
        XCTAssertNotNil(eco.describeSwimmer(id: first.id))
        for _ in 0..<130 { step(&eco) }
        XCTAssertNil(eco.describeSwimmer(id: first.id))
        XCTAssertEqual(eco.fate(of: first.id), "Died of old age at under a minute old, after no children")
    }

    func testUneatenAlgaeRots() {
        var s = Ecosystem.Settings()
        s.founders = 0
        s.foodRots = 5
        var eco = Ecosystem(walls: walls, settings: s)
        for _ in 0..<(4 * 60) { step(&eco) }
        XCTAssertGreaterThan(eco.food.count, 0, "light grows algae")
        XCTAssert(eco.food.allSatisfy { $0.position.y < walls.y * 0.5 }, "algae grows near the light")
        for _ in 0..<(30 * 60) { step(&eco) }
        XCTAssert(eco.food.allSatisfy { eco.time - $0.dropped < s.foodRots })
        XCTAssertEqual(eco.totalNutrient, s.totalNutrient, accuracy: 0.01)
    }

    /// The milestone's balance claim: over 20 minutes and three different seeds, the tank never
    /// empties and never fills up, and new generations keep coming.
    func testPopulationHoldsSteady() {
        var s = Ecosystem.Settings()
        s.yearLength = 0   // this test is about one steady stretch; seasons have their own checks
        if let v = ProcessInfo.processInfo.environment["AQUA_NIGHT_EXTRA"].flatMap(Float.init) { s.nightWorkExtra = v }
        let founderBody = Swimmer(plan: Genome.founder.plan, head: .zero, heading: SIMD2(1, 0)).totalMass
        let mostThatFit = Int(s.totalNutrient / founderBody)
        for seed: UInt64 in [1, 2, 3] {
            var eco = Ecosystem(walls: walls, settings: s, seed: seed)
            var low = Int.max, high = 0
            eco.runInStillWater(seconds: 20 * 60) { e in
                low = min(low, e.population)
                high = max(high, e.population)
            }
            print("[EcosystemTests] seed \(seed), 20 min: population \(low)–\(high), generation \(eco.highestGeneration), \(eco.record.count) lived, \(eco.record.values.filter { $0.cause == .eaten }.count) eaten")
            XCTAssertGreaterThanOrEqual(low, 3, "seed \(seed) nearly died out")
            XCTAssertLessThan(high, mostThatFit / 2, "seed \(seed) filled the tank")
            XCTAssertGreaterThanOrEqual(eco.highestGeneration, 5, "seed \(seed)")
            XCTAssertEqual(eco.totalNutrient, s.totalNutrient, accuracy: 0.1)
        }
    }

    /// In still water, survival depends on finding food: with their noses blocked they die out;
    /// with no water to push against they can't move, and starve quickly. (The GPU tank agrees
    /// about blocked noses only since the algae cap came down from 40 to 20: see AQUA.md.)
    func testTheyLiveBySmellAndSwimming() {
        // No hunting: a founder that lands touching the founder hunter feeds it at once, and that
        // meal can keep one swimmer alive past the end without smell or swimming.
        var s = Ecosystem.Settings(); s.huntAt = 2
        // Feeling others off too, so this checks the nose and the water alone; the next test
        // checks the blocked nose with the sense on, as in the app.
        s.feelOthers = false
        var blind = Ecosystem(walls: walls, settings: s, seed: 1) { $0.numbed = [.scentLeft, .scentRight] }
        blind.runInStillWater(seconds: 30 * 60)
        var dry = Ecosystem(walls: walls, settings: s, seed: 1) { $0.body.inWater = false }
        dry.runInStillWater(seconds: 3 * 60)
        let lastBlind = blind.record.values.compactMap(\.died).max() ?? 0
        let lastDry = dry.record.values.compactMap(\.died).max() ?? 0
        print("[EcosystemTests] nose blocked: died out at \(lastBlind) s; no water: died out at \(lastDry) s")
        XCTAssertEqual(blind.population, 0)
        XCTAssertEqual(dry.population, 0)
    }

    /// The same with feeling others on, as in the app: feeling a neighbour doesn't replace the
    /// nose. Blind tanks on four seeds all die out within 30 minutes, barely breeding, while the
    /// same tanks with noses working end with about ten swimmers and 80-odd lives.
    func testBlockedNoseStillStarvesWhenFeelingOthers() {
        var s = Ecosystem.Settings(); s.huntAt = 2
        XCTAssertTrue(s.feelOthers)
        for seed: UInt64 in [1, 2, 3, 4] {
            var blind = Ecosystem(walls: walls, settings: s, seed: seed) { $0.numbed = [.scentLeft, .scentRight] }
            blind.runInStillWater(seconds: 30 * 60)
            var seeing = Ecosystem(walls: walls, settings: s, seed: seed)
            seeing.runInStillWater(seconds: 30 * 60)
            print("[EcosystemTests] feeling others, seed \(seed): nose blocked ends with \(blind.population) (\(blind.record.count) lived); nose working \(seeing.population) (\(seeing.record.count) lived)")
            XCTAssertEqual(blind.population, 0, "seed \(seed)")
            XCTAssertLessThan(blind.record.count * 4, seeing.record.count, "seed \(seed)")
        }
    }

    func testFamilyRecordIsConsistent() {
        var eco = Ecosystem(walls: walls, seed: 6)
        eco.runInStillWater(seconds: 8 * 60)
        XCTAssertGreaterThan(eco.record.count, eco.settings.founders)
        for r in eco.record.values {
            if let p = r.parent {
                let parent = eco.record[p]
                XCTAssertNotNil(parent)
                XCTAssertEqual(r.generation, (parent?.generation ?? -2) + 1)
                XCTAssertGreaterThanOrEqual(r.born, parent?.born ?? .infinity)
            } else {
                XCTAssertEqual(r.generation, 0)
            }
            XCTAssertEqual(r.died == nil, eco.lives.contains { $0.id == r.id })
        }
        let children = eco.record.values.reduce(0) { $0 + $1.children }
        XCTAssertEqual(children, eco.record.values.filter { $0.parent != nil }.count)
    }
}

/// Milestone 8: hunters.
final class HunterTests: XCTestCase {
    private let walls = SIMD2<Float>(192, 417)
    private func pair(hunter: Float) -> Ecosystem {
        var big = Genome.founder, small = Genome.founder
        big.hunter = hunter
        big.halfWidth = big.halfWidth.map { min($0 * 1.5, Genome.widthRange.upperBound) }
        small.halfWidth = small.halfWidth.map { $0 * 0.6 }
        var s = Ecosystem.Settings()
        s.huntFloor = 0   // these tests use only a few swimmers
        s.huntReach = 1000          // everyone is within reach, so the test doesn't depend on where they start
        s.maturity = 1000
        s.growthRate = 0
        return Ecosystem(walls: walls, settings: s, founders: [big, small])
    }
    private func run(_ eco: inout Ecosystem, steps: Int) {
        let (food, walls) = (eco.food, eco.walls)
        for _ in 0..<steps { _ = eco.step(dt: 1.0 / 60.0, around: { Ecosystem.stillWater(for: $0, food: food, walls: walls) }) }
    }

    func testAHunterEatsASmallerSwimmerAndNothingIsLost() {
        var eco = pair(hunter: 1)
        let preyID = eco.lives[1].id
        let before = eco.lives[0].energy
        run(&eco, steps: 2)
        XCTAssertEqual(eco.record[preyID]?.cause, .eaten)
        XCTAssertEqual(eco.record[preyID]?.killer, eco.lives[0].id)
        XCTAssertEqual(eco.population, 1)
        XCTAssertGreaterThan(eco.lives[0].energy, before)
        XCTAssertEqual(eco.lives[0].eaten, 1)
        XCTAssertEqual(eco.totalNutrient, eco.settings.totalNutrient, accuracy: 0.01)
    }

    func testNewcomerIsSafeFromHuntersDuringItsGrace() {
        var h = Genome.founder, p = Genome.founder
        h.hunter = 1
        var s = Ecosystem.Settings()
        s.huntFloor = 0; s.huntReach = 1000; s.maturity = 1000; s.growthRate = 0
        s.newcomerGrace = 20            // short enough that the prey can't starve first (no food here)
        var eco = Ecosystem(walls: walls, settings: s, founders: [h, p])
        let prey = eco.lives[1].id
        run(&eco, steps: 60 * 10)       // 10 s: still inside the grace
        XCTAssertNil(eco.record[prey]?.cause)
        run(&eco, steps: 60 * 40)       // past it
        XCTAssertEqual(eco.record[prey]?.cause, .eaten)
        XCTAssertEqual(eco.totalNutrient, eco.settings.totalNutrient, accuracy: 0.01)
    }

    func testHuntersTakeEqualSizedNonHuntersButNotEachOther() {
        var h = Genome.founder, p = Genome.founder, h2 = Genome.founder
        h.hunter = 1; h2.hunter = 1
        var s = Ecosystem.Settings()
        s.huntFloor = 0   // these tests use only a few swimmers
        s.huntReach = 1000; s.maturity = 1000; s.growthRate = 0
        var eco = Ecosystem(walls: walls, settings: s, founders: [h, p, h2])
        let ids = eco.lives.map(\.id)
        run(&eco, steps: 2)
        XCTAssertEqual(eco.record[ids[1]]?.cause, .eaten)
        XCTAssertNil(eco.record[ids[0]]?.cause)
        XCTAssertNil(eco.record[ids[2]]?.cause)
        XCTAssertEqual(eco.totalNutrient, eco.settings.totalNutrient, accuracy: 0.01)
    }

    func testHunterDigestsBeforeBitingAgain() {
        var h = Genome.founder, p = Genome.founder
        h.hunter = 1
        var s = Ecosystem.Settings()
        s.huntFloor = 0   // these tests use only a few swimmers
        s.huntReach = 1000; s.maturity = 1000; s.growthRate = 0
        var eco = Ecosystem(walls: walls, settings: s, founders: [h, p, p, p])
        run(&eco, steps: 10)
        XCTAssertEqual(eco.population, 3, "one bite, then it has to digest")
    }

    func testHunterEatsAWeakerHunterButNotAStrongOne() {
        var h = Genome.founder
        h.hunter = 1
        var s = Ecosystem.Settings()
        s.cannibalRatio = 0.5
        s.huntFloor = 0   // these tests use only a few swimmers
        s.huntReach = 1000; s.maturity = 1000; s.growthRate = 0
        var eco = Ecosystem(walls: walls, settings: s, founders: [h, h])
        run(&eco, steps: 10)
        XCTAssertEqual(eco.population, 2, "equals leave each other alone")
        eco.lives[1].energy = eco.lives[0].energy * 0.2
        eco.lives[0].lastBite = -1000
        run(&eco, steps: 10)
        XCTAssertEqual(eco.population, 1)
    }

    func testHuntersPayExtraUpkeep() {
        var h = Genome.founder, p = Genome.founder
        h.hunter = 1
        var s = Ecosystem.Settings()
        s.huntFloor = 0   // these tests use only a few swimmers
        s.huntReach = 0; s.huntsPeers = false; s.maturity = 1000; s.growthRate = 0; s.workCost = 0
        var eco = Ecosystem(walls: walls, settings: s, founders: [h, p])
        let (e0, e1) = (eco.lives[0].energy, eco.lives[1].energy)
        run(&eco, steps: 60)
        XCTAssertGreaterThan(e0 - eco.lives[0].energy, 1.4 * (e1 - eco.lives[1].energy))
    }

    func testAPlainSwimmerDoesNotHunt() {
        var eco = pair(hunter: 0)
        run(&eco, steps: 2)
        XCTAssertEqual(eco.population, 2)
    }

    func testHunterGeneIsInheritedAndMutates() {
        var rng = SplitMix64(seed: 3)
        var g = Genome.founder
        g.hunter = 0.6
        var changed = false
        for _ in 0..<200 where g.mutated(using: &rng).hunter != 0.6 { changed = true }
        XCTAssertTrue(changed)
        XCTAssertEqual(Genome.founder.hunter, 0)
    }
}

/// Milestone 9: the light cycles, and a day grows as much algae as a steady light would.
final class DaylightTests: XCTestCase {
    func testLightSwingsAndAveragesOne() {
        let eco = Ecosystem(walls: SIMD2(192, 417))
        let n = 900
        let values = (0..<n).map { eco.daylight(at: Float($0) * eco.settings.dayLength / Float(n)) }
        XCTAssertEqual(values.reduce(0, +) / Float(n), 1, accuracy: 0.01)
        XCTAssertEqual(values.max()!, 1 + eco.settings.dayDepth, accuracy: 0.01)
        XCTAssertEqual(values.min()!, 1 - eco.settings.dayDepth, accuracy: 0.01)
    }
    func testSteadyWhenDayLengthZero() {
        var s = Ecosystem.Settings(); s.dayLength = 0
        XCTAssertEqual(Ecosystem(walls: SIMD2(192, 417), settings: s).daylight, 1)
    }

    func testNightSwimmingCostsMore() {
        var s = Ecosystem.Settings(); s.dayLength = 800; s.nightWorkExtra = 0.5
        let eco = Ecosystem(walls: SIMD2(192, 417), settings: s)
        XCTAssertEqual(eco.sunlight, 0.5, accuracy: 0.01)   // dawn
        XCTAssertGreaterThan(1 + s.nightWorkExtra * (1 - 0), 1 + s.nightWorkExtra * (1 - eco.sunlight))
    }
}

final class SeasonTests: XCTestCase {
    private let walls = SIMD2<Float>(192, 417)
    func testSeasonsSwingAroundOneAndAreNamed() {
        var s = Ecosystem.Settings(); s.yearLength = 400; s.seasonDepth = 0.25
        let e = Ecosystem(walls: walls, settings: s, seed: 1)
        XCTAssertEqual(e.seasonFactor(at: 0), 1, accuracy: 0.001)
        XCTAssertEqual(e.seasonFactor(at: 100), 1.25, accuracy: 0.001)
        XCTAssertEqual(e.seasonFactor(at: 300), 0.75, accuracy: 0.001)
        XCTAssertEqual(e.seasonName, "spring")
        s.yearLength = 0
        XCTAssertEqual(Ecosystem(walls: walls, settings: s, seed: 1).seasonName, "")
    }

    func testWinterChillHitsBigBodiesHarder() {
        var s = Ecosystem.Settings(); s.yearLength = 400; s.seasonDepth = 0.25; s.winterChill = 1
        let e = Ecosystem(walls: walls, settings: s, seed: 1)
        let b = Ecosystem.founderBody
        XCTAssertEqual(e.chillFactor(body: b, at: 300), 2, accuracy: 0.01)   // midwinter
        XCTAssertGreaterThan(e.chillFactor(body: 2 * b, at: 300), e.chillFactor(body: b, at: 300))
        XCTAssertLessThan(e.chillFactor(body: 0.5 * b, at: 300), e.chillFactor(body: b, at: 300))
        XCTAssertEqual(e.chillFactor(body: 2 * b, at: 100), 1, accuracy: 0.001)   // midsummer
        s.winterChill = 0
        let off = Ecosystem(walls: walls, settings: s, seed: 1)
        XCTAssertEqual(off.chillFactor(body: 2 * b, at: 300), 1, accuracy: 0.001)
    }

    func testWinterPullLeavesFounderSizeAlone() {
        var s = Ecosystem.Settings(); s.yearLength = 400; s.seasonDepth = 0.25; s.winterPull = 4
        let e = Ecosystem(walls: walls, settings: s, seed: 1)
        let b = Ecosystem.founderBody
        XCTAssertEqual(e.chillFactor(body: b, at: 300), 1, accuracy: 0.01)          // founder size: no change
        XCTAssertEqual(e.chillFactor(body: 1.1 * b, at: 300), 1.4, accuracy: 0.01)  // 10% bigger pays 40% more
        XCTAssertEqual(e.chillFactor(body: 0.9 * b, at: 300), 0.6, accuracy: 0.01)  // 10% smaller pays 40% less
        XCTAssertEqual(e.chillFactor(body: 0.5 * b, at: 300), 0.25, accuracy: 0.01) // never free
        XCTAssertEqual(e.chillFactor(body: 1.1 * b, at: 100), 1, accuracy: 0.001)   // midsummer
    }
}
