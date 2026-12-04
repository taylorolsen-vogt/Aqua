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
        var settings = Ecosystem.Settings()
        settings.strangersBelow = Int(env["AQUA_STRANGERS"] ?? "") ?? 3   // as in the app (Tank.swift)
        settings.winterPull = 16   // as in the app; AQUA_PULL=0 turns it off
        settings.hunterVisitEvery = 7200; settings.hunterVisitorAfter = 1800
        if let v = env["AQUA_CANNIBAL"].flatMap(Float.init) { settings.cannibalRatio = v }
        if let v = env["AQUA_HUNTER_UPKEEP"].flatMap(Float.init) { settings.hunterUpkeep = v }
        if let v = env["AQUA_VISITOR"].flatMap(Float.init) { settings.hunterVisitorAfter = v }
        if let v = env["AQUA_SEASON_DEPTH"].flatMap(Float.init) { settings.seasonDepth = v }
        if let v = env["AQUA_CHILL"].flatMap(Float.init) { settings.winterChill = v }
        if let v = env["AQUA_PULL"].flatMap(Float.init) { settings.winterPull = v }
        if let v = env["AQUA_GRACE"].flatMap(Float.init) { settings.newcomerGrace = v }
        if let v = env["AQUA_BODY_SIZE"].flatMap(Float.init) { settings.mutation.bodySize = v }
        if let v = env["AQUA_BODY_CHANCE"].flatMap(Float.init) { settings.mutation.bodyChance = v }
        if let v = env["AQUA_NIGHT_EXTRA"].flatMap(Float.init) { settings.nightWorkExtra = v }
        var eco = Ecosystem(walls: SIMD2(192, 417), settings: settings, seed: UInt64(env["AQUA_SEED"] ?? "11") ?? 11)
        let samples = eco.longRun(hours: hours, sampleHours: Float(env["AQUA_SAMPLE"] ?? "") ?? max(1, hours / 12)) { s in
            print("LONGRUN " + s.row); fflush(stdout)   // rows appear as the run goes, so a long run can be watched
        }
        XCTAssertFalse(samples.isEmpty)
        print("LONGRUN ended at \(eco.time / 3600) h of \(hours), alive \(eco.population), nutrient \(eco.totalNutrient) of \(eco.settings.totalNutrient)")
        XCTAssertGreaterThan(eco.population, 0)
        let tree = FamilyTree(record: eco.record)
        let spans = tree.lineages.map { $0.lasted(now: eco.time) / 3600 }.sorted()
        if !spans.isEmpty {
            let dead = tree.lineages.filter(\.isExtinct).count
            print(String(format: "LONGRUN lines: %d ever, %d died out, %d alive; lasted median %.1f h, longest %.1f h, shortest %.1f h",
                         spans.count, dead, spans.count - dead, spans[spans.count / 2], spans.last!, spans.first!))
        }
        // Where the lines came from: the starting swimmers, or outsiders who swam in later.
        let starters = tree.lineages.filter { $0.startedAt == 0 }
        let arrivals = tree.lineages.filter { $0.startedAt > 0 }
        func median(_ l: [FamilyTree.Lineage]) -> Float { l.isEmpty ? 0 : l.map { $0.lasted(now: eco.time) / 3600 }.sorted()[l.count / 2] }
        print(String(format: "LONGRUN lines from the start: %d (%d alive, median %.1f h); arrivals later: %d (%d alive, median %.1f h, %d lasted under 1 h)",
                     starters.count, starters.filter { !$0.isExtinct }.count, median(starters),
                     arrivals.count, arrivals.filter { !$0.isExtinct }.count, median(arrivals),
                     arrivals.filter { $0.lasted(now: eco.time) < 3600 }.count))
        let fate = tree.arrivalFates()
        print(String(format: "LONGRUN arrivals ended: %d starved, %d eaten, %d of old age, %d still swimming; %d of them bred; those who died had lived a median of %.0f min",
                     fate.starved, fate.eaten, fate.oldAge, fate.alive, fate.bred, fate.medianLived / 60))
        for (label, start) in [("starting lines", true), ("arrivals' lines", false)] {
            let c = tree.childFates(fromStart: start)
            print(String(format: "LONGRUN children in %@: %d starved, %d eaten, %d of old age, %d still swimming; those who died had lived a median of %.0f min",
                         label, c.starved, c.eaten, c.oldAge, c.alive, c.medianLived / 60))
        }
        let depth = tree.depthSummary()
        print(String(format: "LONGRUN depth: %d lines, %d died out; those reached a median of %d generations (deepest %d), %d never got past their founder's children; deepest line still alive: %d generations",
                     depth.lines, depth.extinct, depth.median, depth.deepest, depth.shallow, depth.aliveDepth))
        let bodies = tree.bodiesByLasting()
        for (label, b) in [("lines 10+ generations deep", bodies.lasting), ("shorter lines", bodies.brief)] {
            print(String(format: "LONGRUN bodies in %@: %d creatures, width %.2f, tail %.2f, beat %.2f/s, hunter gene %.2f", label, b.creatures, b.width, b.tail, b.beat, b.hunter))
        }
        let settled = eco
        for k in tree.selectionBySeason({ settled.seasonName(at: $0) }) {
            print(String(format: "LONGRUN selection %@: %d starved, width %.3f; %d births, parents' width %.3f; gap %+.3f",
                         k.season, k.starved, k.starvedWidth, k.births, k.parentWidth, k.gap))
        }
        for a in samples.bySeason {
            print(String(format: "LONGRUN season %@: %d samples, pop %.1f, hunters %.1f, born %.1f, starved %.1f, width %.2f ±%.3f, tail %.2f, beat %.2f/s", a.season, a.samples, a.population, a.hunters, a.born, a.starved, a.width, a.spread, a.tail, a.beat))
        }
    }

    /// Samples carry their season, and the report groups them by it.
    func testReportGroupsSamplesBySeason() {
        var settings = Ecosystem.Settings()
        settings.yearLength = 1200   // 20-minute year, so one hour passes three
        settings.strangersBelow = 3   // as in the app: this test is about the report, and a tank that empties early cuts the half hour short
        var eco = Ecosystem(walls: SIMD2(192, 417), settings: settings, seed: 4)
        let s = eco.longRun(hours: 0.5, sampleHours: 0.05)
        XCTAssertTrue(s.allSatisfy { !$0.season.isEmpty })
        let by = s.bySeason
        XCTAssertGreaterThanOrEqual(by.count, 3)
        XCTAssertEqual(by.reduce(0) { $0 + $1.samples }, s.count)
        XCTAssertTrue(by.allSatisfy { $0.width > 0 && $0.tail > 0 && $0.beat > 0 })
    }

    /// The width spread is zero for identical swimmers and grows when their bodies differ.
    func testSampleMeasuresWidthSpread() {
        let same = Ecosystem(walls: SIMD2(192, 417), founders: [Genome.founder, Genome.founder], seed: 4)
        XCTAssertEqual(same.traitSample()!.bodySpread, 0, accuracy: 1e-5)
        var wide = Genome.founder; wide.halfWidth = wide.halfWidth.map { $0 + 0.4 }
        let mixed = Ecosystem(walls: SIMD2(192, 417), founders: [Genome.founder, wide], seed: 4)
        XCTAssertEqual(mixed.traitSample()!.bodySpread, 0.2, accuracy: 1e-4)   // half the gap, for two
    }

    /// Hunters rise and fall in waves, and with the app's settings a tank sometimes is all hunters
    /// for a while. Feeling others must not make that more common, nor let a tank die out (counted
    /// directly: a stranger can arrive in the same step the last swimmer dies). It was first thought
    /// to (one seed, seasons off, AQUA.md 2026-12-04). With the app's settings, seasons on, five
    /// seeds: 8 of 25 samples all hunters with the sense, 10 without; over two hours 11 of 45 vs 16,
    /// and without the sense three tanks emptied, with it none. Still water only: the app's moving
    /// water runs on the GPU and isn't in these tests.
    func testFeelingOthersDoesNotLetHuntersTakeOver() {
        func run(feelOthers: Bool) -> (allHunters: [String], emptied: Int) {
            var found: [String] = [], emptied = 0
            for seed in UInt64(11)...15 {
                var settings = Ecosystem.Settings()   // seasons on, as in the app
                settings.winterPull = 16
                settings.strangersBelow = 3
                settings.hunterVisitEvery = 7200; settings.hunterVisitorAfter = 1800
                settings.feelOthers = feelOthers
                var eco = Ecosystem(walls: SIMD2(192, 417), settings: settings, seed: seed)
                let s = eco.longRun(hours: 1, sampleHours: 0.25)
                emptied += eco.emptied
                if feelOthers { XCTAssertEqual(eco.emptied, 0, "seed \(seed) died out with the sense on") }
                found += s.filter { $0.population >= 4 && $0.hunters == $0.population }.map { "seed \(seed): \($0.hunters)/\($0.population)" }
            }
            return (found, emptied)
        }
        let on = run(feelOthers: true), off = run(feelOthers: false)
        print("[Aqua] every swimmer a hunter, of 25 samples: \(on.allHunters.count) feeling others, \(off.allHunters.count) without; tanks emptied: \(on.emptied) vs \(off.emptied) (\(on.allHunters))")
        XCTAssertLessThanOrEqual(on.allHunters.count, off.allHunters.count, "feeling others: \(on.allHunters); without: \(off.allHunters)")
    }

    /// The die-out count sees a tank empty even when a stranger refills it in the same step.
    func testEmptiedCountsDieOutsHiddenByStrangers() {
        var settings = Ecosystem.Settings()
        settings.strangersBelow = 3
        settings.strangerEvery = 100000
        settings.founders = 1
        settings.lifespan = 5
        var eco = Ecosystem(walls: SIMD2(192, 417), settings: settings, seed: 4)
        eco.runInStillWater(seconds: 120, dt: 1.0 / 30.0)
        XCTAssertGreaterThan(eco.population, 0)
        XCTAssertGreaterThan(eco.emptied, 0)
    }

    /// A stranger arrives only when the tank is nearly empty, and the nutrient still adds up.
    func testStrangerArrivesWhenTankIsLow() {
        var settings = Ecosystem.Settings()
        settings.strangersBelow = 3
        settings.strangerEvery = 60
        settings.founders = 1
        settings.lifespan = 20   // everyone dies young, so the tank keeps running low
        var eco = Ecosystem(walls: SIMD2(192, 417), settings: settings, seed: 4)
        eco.runInStillWater(seconds: 200, dt: 1.0 / 30.0)
        XCTAssertGreaterThan(eco.population, 0)
        XCTAssertGreaterThanOrEqual(eco.record.values.filter { $0.parent == nil }.count, 3)
        XCTAssertEqual(eco.totalNutrient, eco.settings.totalNutrient, accuracy: 0.5)
    }
}

extension LongRunTests {
    /// With the tank completely empty, a stranger comes at once, not after the usual gap.
    func testEmptyTankGetsStrangerAtOnce() {
        var settings = Ecosystem.Settings()
        settings.strangersBelow = 3
        settings.strangerEvery = 100000
        settings.founders = 1
        settings.lifespan = 5
        var eco = Ecosystem(walls: SIMD2(192, 417), settings: settings, seed: 4)
        eco.runInStillWater(seconds: 120, dt: 1.0 / 30.0)
        XCTAssertGreaterThan(eco.population, 0)
        XCTAssertGreaterThan(eco.record.values.filter { $0.parent == nil }.count, 2)
    }
}

extension LongRunTests {
    /// Past 291 h (2^20 s) the clock must still tick.
    func testClockKeepsTickingPastTwoToTheTwentySeconds() {
        var settings = Ecosystem.Settings()
        settings.strangersBelow = 3
        var eco = Ecosystem(walls: SIMD2(192, 417), settings: settings, seed: 4)
        let saved = eco.saved()
        var late = saved; late.time = 1_048_500
        eco = Ecosystem(restoring: late, settings: settings)!
        eco.runInStillWater(seconds: 300, dt: 1.0 / 30.0)
        XCTAssertGreaterThan(eco.time, 1_048_700)
    }
}

extension LongRunTests {
    /// A tank with no hunter gets a visiting one once, and the nutrient still adds up.
    func testHunterVisitsATankWithoutOne() {
        var settings = Ecosystem.Settings()
        settings.hunterVisitEvery = 100000
        var plain = Genome.founder; plain.hunter = 0
        let founders = (0..<8).map { _ in plain }
        var eco = Ecosystem(walls: SIMD2(192, 417), settings: settings, founders: founders, seed: 5)
        eco.runInStillWater(seconds: 300, dt: 1.0 / 30.0)
        XCTAssertGreaterThanOrEqual(eco.record.values.filter { $0.genome.hunter >= 0.5 && $0.parent == nil }.count, 1)
        XCTAssertEqual(eco.totalNutrient, eco.settings.totalNutrient, accuracy: 0.5)
    }

    /// With the option on, exactly one hunter visits a steady tank; the nutrient still adds up.
    /// Founders without the hunter gene, since a living hunter (like the founder one) keeps the visitor away.
    func testHunterVisitorArrivesOnce() {
        var settings = Ecosystem.Settings()
        settings.hunterVisitorAfter = 600
        var plain = Genome.founder; plain.hunter = 0
        let founders = (0..<8).map { _ in plain }
        var eco = Ecosystem(walls: SIMD2(192, 417), settings: settings, founders: founders, seed: 2)
        eco.runInStillWater(seconds: 1500, dt: 1.0 / 30.0)
        let visitors = eco.record.values.filter { $0.parent == nil && $0.genome.hunter >= 1 }
        XCTAssertEqual(visitors.count, 1)
        XCTAssertEqual(eco.totalNutrient, eco.settings.totalNutrient, accuracy: 0.5)
    }
}
