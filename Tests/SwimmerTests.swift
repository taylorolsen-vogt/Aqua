import simd
import XCTest

/// Milestone 2's claims, measured: the swimmer moves only by pushing water, and the push that
/// moves it comes mostly from its tail fin.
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
        XCTAssertGreaterThan(bodiesPerSecond, 0.8, "should swim head first at a useful speed")
    }

    /// A gentler beat goes slower and costs less, and never backward. (When either end could
    /// shed the wake, a beat below ~60% settled into swimming tail first, at full cost.)
    func testGentlerBeatIsSlowerAndCheaper() {
        var last: (speed: Float, work: Float)? = nil
        for drive: Float in [1, 0.8, 0.6, 0.5, 0.4, 0.3, 0.2, 0.1] {
            var s = Swimmer(plan: .firstSwimmer, head: SIMD2(100, 100), heading: SIMD2(1, 0))
            s.command.drive = drive
            let water = [SIMD2<Float>](repeating: .zero, count: s.plan.nodeCount)
            for _ in 0..<300 { _ = s.step(dt: dt, water: water) }
            let c0 = s.centre, w0 = s.muscleWork
            for _ in 0..<600 { _ = s.step(dt: dt, water: water) }
            let speed = (s.centre.x - c0.x) / 10, work = (s.muscleWork - w0) / 10
            print("[Aqua] beat \(drive): \(speed) cells/s, work \(work)/s")
            XCTAssertGreaterThan(speed, 1, "beat \(drive) should still swim head first")
            if let last {
                XCTAssertLessThan(speed, last.speed, "beat \(drive) should be slower")
                XCTAssertLessThan(work, last.work, "beat \(drive) should cost less")
            }
            last = (speed, work)
        }
    }

    /// The first stroke from rest is lopsided and sets it off at a slight angle (about 15°);
    /// after that it holds its line.
    func testHoldsItsLineAfterTheFirstStroke() {
        var s = Swimmer(plan: .firstSwimmer, head: SIMD2(100, 100), heading: SIMD2(1, 0))
        let water = [SIMD2<Float>](repeating: .zero, count: s.plan.nodeCount)
        func run(_ seconds: Float) { for _ in 0..<Int(seconds / dt) { _ = s.step(dt: dt, water: water) } }
        run(2)
        let a = s.centre
        run(4)
        let b = s.centre
        run(4)
        let c = s.centre
        let first = simd_normalize(b - a), second = simd_normalize(c - b)
        let degrees = acos(min(1, simd_dot(first, second))) * 180 / .pi
        print("[Aqua] set off at \(atan2(first.y, first.x) * 180 / .pi)°, then turned \(degrees)° over 4 s")
        XCTAssertLessThan(abs(atan2(first.y, first.x)), 0.5, "the first stroke shouldn't send it far off course")
        XCTAssertLessThan(degrees, 3, "should keep straight once under way")
    }

    /// Turn the water off and the body can only wriggle in place: nothing to push against.
    func testGoesNowhereWithoutWater() {
        let (s, _) = swim(seconds: 10, inWater: false)
        XCTAssertLessThan(simd_length(distance(s, from: start)), 0.01)
        XCTAssertLessThan(simd_length(s.momentum), 0.01)
    }

    /// Every push forward is matched by a push back on the water (Newton's third law). Some of
    /// that water is still being carried along beside the body; the rest was given to the tank.
    func testMomentumGoesIntoTheWater() {
        let (s, given) = swim(seconds: 10)
        XCTAssertLessThan(simd_length(s.momentum + s.carriedMomentum + given), 0.05)
        XCTAssertLessThan(given.x, 0, "water should be pushed backward, toward the tail")
    }

    /// A limp body is carried by the current.
    func testCurrentCarriesALimpBody() {
        let (s, _) = swim(seconds: 10, muscles: false, current: SIMD2(0, 5))
        XCTAssertEqual(distance(s, from: start).y, 50, accuracy: 2)
    }

    /// The tail fin makes most of the thrust: cut it off and the same muscles go about a third
    /// as far. Thrust comes from the water's inertia: the swinging body sets water moving
    /// sideways, hands it back along itself and leaves it behind at the tail, and the broader the
    /// tail the more water it throws. (With drag alone, as in the first version, the finless body
    /// still made 90% of the distance.)
    func testTailFinMatters() {
        var finless = BodyPlan.firstSwimmer
        finless.halfWidth = [1.3, 1.9, 2.2, 2.2, 2.0, 1.8, 1.5, 1.2, 0.9, 0.7, 0.6, 0.5, 0.4, 0.3]
        let (withFin, _) = swim(seconds: 10)
        let (without, _) = swim(seconds: 10, plan: finless)
        let fin = simd_length(distance(withFin, from: start)), none = simd_length(distance(without, from: start))
        print("[Aqua] with tail fin \(fin) cells, without \(none)")
        XCTAssertLessThan(none, fin * 0.5)
    }

    /// Run the muscle wave from tail to head instead. A body without a tail fin, like an eel,
    /// swims backward. With the fin it can't back up: the flapping fin still pushes forward, but
    /// the wrong-way wave wastes most of that push.
    func testReversedWave() {
        var eel = BodyPlan.firstSwimmer
        eel.halfWidth = [1.3, 1.9, 2.2, 2.2, 2.0, 1.8, 1.5, 1.2, 0.9, 0.7, 0.6, 0.5, 0.4, 0.3]
        eel.waves = -eel.waves
        let (backward, _) = swim(seconds: 10, plan: eel)
        XCTAssertLessThan(distance(backward, from: start).x, -50, "an eel reversing its wave backs up")
        var fish = BodyPlan.firstSwimmer
        fish.waves = -fish.waves
        let (reversed, _) = swim(seconds: 10, plan: fish), (normal, _) = swim(seconds: 10)
        print("[Aqua] reversed wave: eel \(distance(backward, from: start).x) cells, fish \(distance(reversed, from: start).x) (normal \(distance(normal, from: start).x))")
        XCTAssertLessThan(simd_length(distance(reversed, from: start)), simd_length(distance(normal, from: start)) * 0.6)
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
