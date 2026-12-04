import simd
import XCTest

/// Genomes: the founder is milestone 3's creature, children differ a little from their parents,
/// and genes never leave the ranges the physics can handle.
final class GenomeTests: XCTestCase {
    func testFounderIsTheFirstSwimmer() {
        let g = Genome.founder
        XCTAssertEqual(g.halfWidth, BodyPlan.firstSwimmer.halfWidth)
        XCTAssertEqual(g.frequency, BodyPlan.firstSwimmer.frequency)
        XCTAssertEqual(g.brain, Brain.firstBrain.weights)
        XCTAssertEqual(g.halfWidth.count, Genome.nodeCount)
        XCTAssertEqual(g.difference(from: g), 0)
    }

    func testSameSeedSameChild() {
        var a = SplitMix64(seed: 7), b = SplitMix64(seed: 7)
        XCTAssertEqual(Genome.founder.mutated(using: &a), Genome.founder.mutated(using: &b))
    }

    /// With the "others" sense off, its brain connections never change and roll no dice: a child
    /// and the random stream after it don't depend on what those connections hold.
    func testOthersConnectionsRestWhileTheSenseIsOff() {
        let others = (0..<Brain.weightCount).filter(Brain.feelsOthers(weight:))
        XCTAssertEqual(others.count, 2 * Brain.hiddenCount)
        var wired = Genome.founder
        for i in others { wired.brain[i] = 0.5 }
        var a = SplitMix64(seed: 11), b = SplitMix64(seed: 11)
        for _ in 0..<50 {
            let ca = Genome.founder.mutated(using: &a), cb = wired.mutated(using: &b)
            XCTAssertTrue(others.allSatisfy { cb.brain[$0] == 0.5 })
            var same = cb; for i in others { same.brain[i] = 0 }
            XCTAssertEqual(same, ca, "everything else comes out the same")
        }
        // Switched on, they evolve like any other connection.
        var on = Genome.Mutation(); on.othersSense = true
        var rng = SplitMix64(seed: 11), g = wired
        for _ in 0..<50 { g = g.mutated(on, using: &rng) }
        XCTAssertTrue(others.contains { g.brain[$0] != 0.5 })
    }

    func testChildrenDifferALittle() {
        var rng = SplitMix64(seed: 3)
        var diffs: [Float] = []
        for _ in 0..<200 { diffs.append(Genome.founder.mutated(using: &rng).difference(from: .founder)) }
        let mean = diffs.reduce(0, +) / Float(diffs.count)
        print(String(format: "[GenomeTests] parent → child difference: mean %.3f, max %.3f", mean, diffs.max()!))
        XCTAssertGreaterThan(mean, 0.005, "children should not be clones")
        XCTAssertLessThan(diffs.max()!, 0.2, "a child should still be mostly its parent")
    }

    func testGenesStayInRangeOverManyGenerations() {
        var rng = SplitMix64(seed: 11)
        var g = Genome.founder
        var strong = Genome.Mutation()
        strong.bodyChance = 1
        strong.brainChance = 1
        for _ in 0..<2000 { g = g.mutated(strong, using: &rng) }
        for w in g.halfWidth { XCTAssert(Genome.widthRange.contains(w)) }
        XCTAssert(Genome.frequencyRange.contains(g.frequency))
        XCTAssert(Genome.wavesRange.contains(g.waves))
        XCTAssert(Genome.amplitudeRange.contains(g.amplitude))
        XCTAssert((0..<1).contains(g.hue))
        XCTAssert(g.brain.allSatisfy { abs($0) <= Genome.weightLimit })
        XCTAssertEqual(g.brain.count, Brain.weightCount)
        // It is still a body that can be built and a brain that can think.
        var c = Creature(body: Swimmer(plan: g.plan, head: SIMD2(96, 200), heading: SIMD2(1, 0)), brain: g.makeBrain())
        let around = Surroundings(water: Array(repeating: .zero, count: Genome.nodeCount), walls: SIMD2(192, 417))
        for _ in 0..<120 { _ = c.step(dt: 1.0 / 60.0, around: around) }
        XCTAssert(c.body.position.allSatisfy { $0.x.isFinite && $0.y.isFinite })
    }

    func testRoundTripsThroughJSON() throws {
        var rng = SplitMix64(seed: 5)
        let g = Genome.founder.mutated(using: &rng)
        let back = try JSONDecoder().decode(Genome.self, from: JSONEncoder().encode(g))
        XCTAssertEqual(back, g)
    }
}

/// The look genes: old saves still load, and the look genes stay in range.
final class LookGeneTests: XCTestCase {
    func testOldSaveWithoutLookGenesLoads() throws {
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Genome.founder)) as! [String: Any]
        for k in ["stripes", "spots", "shimmer", "dorsal", "accent"] { json.removeValue(forKey: k) }
        let old = try JSONDecoder().decode(Genome.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.halfWidth, Genome.founder.halfWidth)
        XCTAssertEqual(old.stripes, 0)
    }

    func testLookGenesStayInRange() {
        var rng = SplitMix64(seed: 5)
        var g = Genome.founder
        var m = Genome.Mutation(); m.lookChance = 1; m.lookSize = 0.5
        for _ in 0..<500 { g = g.mutated(m, using: &rng) }
        for v in [g.stripes, g.spots, g.shimmer, g.dorsal] { XCTAssert((0...1).contains(v)) }
        XCTAssert((-0.5...0.5).contains(g.accent))
    }
}
