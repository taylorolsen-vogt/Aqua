import simd
import XCTest

/// Milestone 2's claims, measured: the swimmer moves only by pushing water.
final class SwimmerTests: XCTestCase {
    private let dt: Float = 1.0 / 60.0

    /// Runs a swimmer for `seconds` in water moving at `current` everywhere (a stand-in for the
    /// GPU fluid). Returns the swimmer and the total push it gave the water.
    private func swim(seconds: Float, plan: BodyPlan = .firstSwimmer, inWater: Bool = true,
                      muscles: Bool = true, current: SIMD2<Float> = .zero) -> (Swimmer, SIMD2<Float>) {
        var s = Swimmer(plan: plan, head: SIMD2(100, 100), heading: SIMD2(1, 0))
        s.inWater = inWater
        s.musclesOn = muscles
        var given = SIMD2<Float>.zero
        let water = [SIMD2<Float>](repeating: current, count: plan.nodeCount)
        for _ in 0..<Int(seconds / dt) {
            given += s.step(dt: dt, water: water).reduce(.zero, +)
        }
        return (s, given)
    }

    private func distance(_ s: Swimmer, from start: SIMD2<Float>) -> SIMD2<Float> { s.centre - start }
    private var start: SIMD2<Float> { Swimmer(plan: .firstSwimmer, head: SIMD2(100, 100), heading: SIMD2(1, 0)).centre }

    func testSwimsForwardInStillWater() {
        let (s, _) = swim(seconds: 10)
        let moved = distance(s, from: start)
        let bodiesPerSecond = moved.x / 10 / s.plan.length
        print("[Aqua] swims \(bodiesPerSecond) body lengths per second")
        XCTAssertGreaterThan(bodiesPerSecond, 0.3, "should swim head first at a useful speed")
        XCTAssertLessThan(abs(moved.y), abs(moved.x) * 0.2, "should keep roughly straight")
    }

    /// Turn the water off and the body can only wriggle in place: nothing to push against.
    func testGoesNowhereWithoutWater() {
        let (s, _) = swim(seconds: 10, inWater: false)
        XCTAssertLessThan(simd_length(distance(s, from: start)), 0.01)
        XCTAssertLessThan(simd_length(s.momentum), 0.01)
    }

    /// Every push forward is matched by a push back on the water (Newton's third law).
    func testMomentumGoesIntoTheWater() {
        let (s, given) = swim(seconds: 10)
        XCTAssertLessThan(simd_length(s.momentum + given), 0.05)
        XCTAssertLessThan(given.x, 0, "water should be pushed backward, toward the tail")
    }

    /// A limp body is carried by the current.
    func testCurrentCarriesALimpBody() {
        let (s, _) = swim(seconds: 10, muscles: false, current: SIMD2(0, 5))
        XCTAssertEqual(distance(s, from: start).y, 50, accuracy: 2)
    }

    /// The tail fin does real work: cut it off and the same muscles go slower.
    /// (Only about 10% slower: with simple drag the whole wriggling body makes thrust. Real fish
    /// get most of theirs from the tail through the water's inertia, which this model lacks.)
    func testTailFinMatters() {
        var finless = BodyPlan.firstSwimmer
        finless.halfWidth = [1.3, 1.9, 2.2, 2.2, 2.0, 1.8, 1.5, 1.2, 0.9, 0.7, 0.6, 0.5, 0.4, 0.3]
        let (withFin, _) = swim(seconds: 10)
        let (without, _) = swim(seconds: 10, plan: finless)
        print("[Aqua] with tail fin \(distance(withFin, from: start).x) cells, without \(distance(without, from: start).x)")
        XCTAssertLessThan(distance(without, from: start).x, distance(withFin, from: start).x * 0.95)
    }

    /// Run the muscle wave from tail to head instead and it swims backward.
    func testReversedWaveSwimsBackward() {
        var reversed = BodyPlan.firstSwimmer
        reversed.waves = -reversed.waves
        let (s, _) = swim(seconds: 10, plan: reversed)
        XCTAssertLessThan(distance(s, from: start).x, -10)
    }

    func testSegmentsKeepTheirLength() {
        let (s, _) = swim(seconds: 5)
        for i in 0..<(s.plan.nodeCount - 1) {
            XCTAssertEqual(simd_distance(s.position[i], s.position[i + 1]), s.plan.segmentLength, accuracy: 0.1)
        }
    }

    func testOutlineIsAStripAlongTheBody() {
        let s = Swimmer(plan: .firstSwimmer, head: SIMD2(100, 100), heading: SIMD2(1, 0))
        let strip = s.outline()
        XCTAssertEqual(strip.count % 2, 0)
        XCTAssertEqual(strip.first!.w, 0, accuracy: 1e-5)
        XCTAssertEqual(strip.last!.w, 1, accuracy: 1e-5)
        XCTAssertEqual(strip.last!.x, 100 - s.plan.length, accuracy: 0.01)
    }
}
