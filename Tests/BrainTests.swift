import simd
import XCTest

/// Milestone 3's claims, measured: a small neural net steers the swimmer from what it senses,
/// and it still moves only by pushing water.
final class BrainTests: XCTestCase {
    private let dt: Float = 1.0 / 60.0

    /// A food smell spreading from one point: strongest there, fading over ~50 cells.
    private func scent(at p: SIMD2<Float>, source: SIMD2<Float>) -> Float {
        exp(-simd_distance_squared(p, source) / (2 * 50 * 50))
    }

    /// Runs a creature in still water. Returns the creature, the closest its head came to the
    /// scent source, and the total push it gave the water.
    private func run(_ creature: Creature, seconds: Float, source: SIMD2<Float>? = nil,
                     walls: SIMD2<Float>? = nil, inWater: Bool = true) -> (Creature, Float, SIMD2<Float>) {
        var c = creature
        c.body.inWater = inWater
        var closest = Float.infinity
        var given = SIMD2<Float>.zero
        for _ in 0..<Int(seconds / dt) {
            let n = c.body.nostrils
            var around = Surroundings(water: Array(repeating: .zero, count: c.body.plan.nodeCount), walls: walls)
            if let source {
                around.scentLeft = scent(at: n.left, source: source)
                around.scentRight = scent(at: n.right, source: source)
                closest = min(closest, simd_distance(c.body.position[0], source))
            }
            given += c.step(dt: dt, around: around).reduce(.zero, +)
        }
        return (c, closest, given)
    }

    private func creature(at head: SIMD2<Float>, heading: SIMD2<Float>, brain: Brain = .firstBrain) -> Creature {
        Creature(body: Swimmer(plan: .firstSwimmer, head: head, heading: heading), brain: brain)
    }

    /// Angle the heading turned through, counterclockwise in grid coordinates (toward perp).
    private func turned(from a: SIMD2<Float>, to b: SIMD2<Float>) -> Float { atan2(cross(a, b), simd_dot(a, b)) }

    // MARK: Muscles take orders

    /// A positive turn command steers toward the left side, perp(heading); negative to the right.
    func testTurnCommandSteers() {
        for sign: Float in [1, -1] {
            var s = Swimmer(plan: .firstSwimmer, head: SIMD2(200, 200), heading: SIMD2(1, 0))
            s.command.turn = sign * MuscleCommand.maxTurn * 0.5
            let start = s.heading
            var angle: Float = 0, last = start
            for _ in 0..<Int(4 / dt) {
                _ = s.step(dt: dt, water: Array(repeating: .zero, count: s.plan.nodeCount))
                angle += turned(from: last, to: s.heading)
                last = s.heading
            }
            print("[Aqua] turn command \(sign > 0 ? "+" : "-")half: turned \(angle) rad in 4 s")
            XCTAssertGreaterThan(sign * angle, 1.0, "should turn steadily toward the commanded side")
        }
    }

    /// Resting muscles don't swim.
    func testZeroDriveRests() {
        var s = Swimmer(plan: .firstSwimmer, head: SIMD2(200, 200), heading: SIMD2(1, 0))
        s.command.drive = 0
        let start = s.centre
        for _ in 0..<Int(5 / dt) { _ = s.step(dt: dt, water: Array(repeating: .zero, count: s.plan.nodeCount)) }
        XCTAssertLessThan(simd_distance(s.centre, start), 0.5)
    }

    // MARK: The brain

    func testBrainHasAGenomeSizedWeightList() {
        XCTAssertEqual(Brain.firstBrain.weights.count, Brain.weightCount)
        XCTAssertEqual(Brain.weightCount, 6 * (9 + 6 + 1) + 2 * (6 + 1))
    }

    /// Whatever the weights and senses, the muscle command stays in range.
    func testAnyBrainGivesSaneCommands() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            var brain = Brain.random(scale: 8, using: &rng)
            for _ in 0..<30 {
                var senses = Senses()
                senses.values = senses.values.map { _ in Float.random(in: -1...1) }
                let cmd = brain.think(senses, dt: dt)
                XCTAssertLessThanOrEqual(abs(cmd.turn), MuscleCommand.maxTurn)
                XCTAssert((0...1).contains(cmd.drive))
                XCTAssert(cmd.turn.isFinite && cmd.drive.isFinite)
            }
        }
    }

    /// Smell on the left, turn left; smell on the right, turn right.
    func testFirstBrainTurnsTowardTheStrongerSmell() {
        for side: Float in [1, -1] {
            var brain = Brain.firstBrain
            var senses = Senses()
            senses[side > 0 ? .scentLeft : .scentRight] = 0.6
            senses[side > 0 ? .scentRight : .scentLeft] = 0.5
            var cmd = MuscleCommand()
            for _ in 0..<60 { cmd = brain.think(senses, dt: dt) }
            XCTAssertGreaterThan(side * cmd.turn, 0.02)
            XCTAssertGreaterThan(cmd.drive, 0.8)
        }
    }

    // MARK: Behaviour in the water

    /// Food smell ahead and to the side: the brain finds the source. With its nose blocked, the
    /// same body swims on past.
    func testFindsFoodBySmell() {
        let source = SIMD2<Float>(260, 150)
        let start = creature(at: SIMD2(100, 260), heading: SIMD2(1, 0))
        let (_, closest, _) = run(start, seconds: 30, source: source)
        var blocked = start
        blocked.numbed = [.scentLeft, .scentRight]
        let (_, blindClosest, _) = run(blocked, seconds: 30, source: source)
        print("[Aqua] closest to food: smelling \(closest) cells, nose blocked \(blindClosest) cells")
        XCTAssertLessThan(closest, 6, "should reach the food")
        XCTAssertGreaterThan(blindClosest, 40, "without smell it shouldn't find it by luck")
    }

    /// Finds it from any starting direction, including facing away.
    func testFindsFoodFromAnyHeading() {
        let source = SIMD2<Float>(200, 200)
        for k in 0..<8 {
            let a = Float(k) * .pi / 4
            let heading = SIMD2(cos(a), sin(a))
            let start = creature(at: source + SIMD2(-90, 0), heading: heading)
            let (_, closest, _) = run(start, seconds: 40, source: source)
            print("[Aqua] from heading \(k * 45)°: closest \(closest)")
            XCTAssertLessThan(closest, 6, "starting heading \(k * 45)°: closest \(closest)")
        }
    }

    /// Swimming at the glass, it turns away before it hits.
    func testTurnsAwayFromTheGlass() {
        let walls = SIMD2<Float>(192, 400)
        for heading in [SIMD2<Float>(1, 0), SIMD2(0.8, 0.6), SIMD2(0.8, -0.6)] {
            let start = creature(at: SIMD2(90, 200), heading: simd_normalize(heading))
            var c = start
            var nearest = Float.infinity
            for _ in 0..<Int(20 / dt) {
                let around = Surroundings(water: Array(repeating: .zero, count: c.body.plan.nodeCount), walls: walls)
                _ = c.step(dt: dt, around: around)
                let head = c.body.position[0]
                nearest = min(nearest, head.x, walls.x - head.x, head.y, walls.y - head.y)
            }
            print("[Aqua] heading \(heading): nearest the head came to the glass \(nearest) cells")
            XCTAssertGreaterThan(nearest, 3, "heading \(heading) touched the glass")
        }
        // Without its feelers it runs into the glass.
        var numb = creature(at: SIMD2(90, 200), heading: SIMD2(1, 0))
        numb.numbed = [.glassLeft, .glassRight]
        var nearest = Float.infinity
        for _ in 0..<Int(20 / dt) {
            _ = numb.step(dt: dt, around: Surroundings(water: Array(repeating: .zero, count: 14), walls: walls))
            nearest = min(nearest, walls.x - numb.body.position[0].x)
        }
        XCTAssertLessThan(nearest, 2)
    }

    // MARK: Still only physics

    /// The brain can only change the muscles: out of water, smelling food, it goes nowhere.
    func testBrainCannotSwimWithoutWater() {
        let start = creature(at: SIMD2(100, 260), heading: SIMD2(1, 0))
        let (c, _, _) = run(start, seconds: 10, source: SIMD2(260, 150), inWater: false)
        XCTAssertLessThan(simd_distance(c.body.centre, start.body.centre), 0.01)
        XCTAssertLessThan(simd_length(c.body.momentum), 0.01)
    }

    /// Steering doesn't make momentum from nothing: whatever the body gains, the water loses.
    func testSteeringConservesMomentum() {
        let start = creature(at: SIMD2(100, 260), heading: SIMD2(1, 0))
        let (c, _, given) = run(start, seconds: 15, source: SIMD2(260, 150))
        XCTAssertLessThan(simd_length(c.body.momentum + c.body.carriedMomentum + given), 0.05)
    }

    // MARK: Senses

    func testGlassFeelers() {
        let walls = SIMD2<Float>(100, 100)
        XCTAssertEqual(Senses.distanceToGlass(from: SIMD2(30, 50), along: SIMD2(1, 0), walls: walls), 70, accuracy: 1e-4)
        XCTAssertEqual(Senses.distanceToGlass(from: SIMD2(30, 50), along: SIMD2(0, -1), walls: walls), 50, accuracy: 1e-4)
        // Heading right next to the right-hand glass, with it ahead-left (perp of +x is +y).
        let body = Swimmer(plan: .firstSwimmer, head: SIMD2(80, 90), heading: SIMD2(1, 0))
        let s = Senses.read(body, Surroundings(water: Array(repeating: .zero, count: 14), walls: walls))
        XCTAssertGreaterThan(s[.glassLeft], s[.glassRight], "the floor (y = 100) is on the left")
        XCTAssertEqual(s[.light], 0.1, accuracy: 0.01)
        var night = Surroundings(water: Array(repeating: .zero, count: 14), walls: walls)
        night.daylight = 0
        XCTAssertEqual(Senses.read(body, night)[.light], 0, accuracy: 1e-6, "no sun, no light at any depth")
    }

    func testSmellIsLogScaled() {
        let body = Swimmer(plan: .firstSwimmer, head: SIMD2(50, 50), heading: SIMD2(1, 0))
        func smell(_ c: Float) -> Float {
            Senses.read(body, Surroundings(water: Array(repeating: .zero, count: 14), scentLeft: c))[.scentLeft]
        }
        XCTAssertEqual(smell(0), 0)
        XCTAssertEqual(smell(-1), 0)
        XCTAssertEqual(smell(100), 1)
        XCTAssertEqual(smell(0.05) - smell(0.005), smell(0.5) - smell(0.05), accuracy: 0.01)
    }
}

/// "See what the swimmers feel": the followed swimmer's senses, as the screen lists them.
final class SenseReadingTests: XCTestCase {
    func testReadingsFollowTheSenses() {
        var s = Senses()
        s[.scentLeft] = 0.8; s[.scentRight] = 0.2
        s[.warmth] = 0.5; s[.light] = 0.9; s[.flowAcross] = -0.4
        s[.glassLeft] = 0; s[.glassRight] = 0.7
        s[.othersLeft] = 0.3; s[.othersRight] = 0
        let r = s.readings
        XCTAssertEqual(r.map(\.name), ["smell, left", "smell, right", "warmth", "light", "current", "glass, left", "glass, right",
                                       "others, left", "others, right"])
        // The card names sides as they look on screen, where `perp(heading)` ("left" in the code)
        // is the swimmer's right, so each pair swaps and the current's sign flips.
        XCTAssertEqual(r.map(\.level), [0.2, 0.8, 0.5, 0.9, 0.4, 0.7, 0, 0, 0.3])
        // Every sense is shown once.
        XCTAssertEqual(r.count, Sense.allCases.count)
        // With the sense switched off in the tank, the card leaves those two bars out.
        XCTAssertEqual(s.readings(feelingOthers: false).map(\.name), Array(r.map(\.name).prefix(7)))
    }

    func testACreatureNearFoodSmellsItOnThatSide() {
        // Head at (100, 100) facing +x (rightward on screen); food below it (perp of +x is +y, and
        // y grows downward on screen), which is the swimmer's right as you see it.
        var c = Creature(body: Swimmer(plan: .firstSwimmer, head: SIMD2(100, 100), heading: SIMD2(1, 0)), brain: .firstBrain)
        let n = c.body.nostrils
        let food = SIMD2<Float>(110, 130)
        func scent(_ p: SIMD2<Float>) -> Float { exp(-simd_distance_squared(p, food) / (2 * 20 * 20)) }
        var around = Surroundings(water: Array(repeating: .zero, count: c.body.plan.nodeCount), walls: SIMD2(400, 400))
        around.scentLeft = scent(n.left); around.scentRight = scent(n.right)
        _ = c.step(dt: 1.0 / 60, around: around)
        let r = c.senses.readings
        XCTAssertGreaterThan(r[1].level, r[0].level, "the card says the food is on its right")
    }

    /// "A brain you can watch": the muscle readings say which way the brain turns and how hard
    /// it beats, and a swimmer smelling food on its right (as seen on screen) shows a right
    /// (positive) turn.
    func testMuscleReadingsShowTheTurnAndBeat() {
        let right = MuscleCommand(turn: MuscleCommand.maxTurn, drive: 0.7).readings
        XCTAssertEqual(right.map(\.name), ["turn", "beat"])
        XCTAssertEqual(right[0].level, 1, accuracy: 1e-6)
        XCTAssertEqual(right[1].level, 0.7, accuracy: 1e-6)
        XCTAssertEqual(MuscleCommand(turn: 1, drive: 2).readings.map(\.level), [1, 1], "clamped")

        var c = Creature(body: Swimmer(plan: .firstSwimmer, head: SIMD2(100, 100), heading: SIMD2(1, 0)), brain: .firstBrain)
        var around = Surroundings(water: Array(repeating: .zero, count: c.body.plan.nodeCount), walls: SIMD2(400, 400))
        around.scentLeft = 0.05; around.scentRight = 0
        for _ in 0..<30 { _ = c.step(dt: 1.0 / 60, around: around) }
        XCTAssertGreaterThan(c.body.command.readings[0].level, 0, "food on its right (on screen) shows a right turn")
        XCTAssertGreaterThan(c.body.command.readings[1].level, 0.5, "the cruise neuron keeps it beating")
        XCTAssertTrue(c.brain.hidden.contains { abs($0) > 0.1 }, "some neuron is lit")
    }
    /// The card's sides are the ones you see. The tank is drawn with y = 0 at the surface and y
    /// growing downward, and x left to right. A swimmer heading right on screen has the water
    /// above it (smaller y) on its left and below it on its right.
    func testCardSidesMatchTheScreen() {
        let head = SIMD2<Float>(100, 100), heading = SIMD2<Float>(1, 0)
        let above = SIMD2<Float>(110, 80)
        let felt = Senses.feelOthers(head: head, heading: heading, others: [above])
        var s = Senses()
        s[.othersLeft] = felt.left; s[.othersRight] = felt.right
        let r = Dictionary(uniqueKeysWithValues: s.readings.map { ($0.name, $0.level) })
        XCTAssertGreaterThan(r["others, left"]!, 0, "a swimmer above one heading right is on its left")
        XCTAssertEqual(r["others, right"]!, 0)
        // A swimmer heading right with the glass's top close above it feels glass on its left.
        var c = Creature(body: Swimmer(plan: .firstSwimmer, head: SIMD2(100, 12), heading: heading), brain: .firstBrain)
        let around = Surroundings(water: Array(repeating: .zero, count: c.body.plan.nodeCount), walls: SIMD2(400, 400))
        _ = c.step(dt: 1.0 / 60, around: around)
        let g = Dictionary(uniqueKeysWithValues: c.senses.readings.map { ($0.name, $0.level) })
        XCTAssertGreaterThan(g["glass, left"]!, g["glass, right"]!, "the surface glass is on its left")
    }

    /// The current bar points toward the side the water comes from (negative = left, drawn on
    /// the left half). A swimmer heading right on screen, with water flowing down the screen
    /// (+y), has it coming from above, its left; water flowing up comes from below, its right.
    func testCurrentBarPointsToWhereTheWaterComesFrom() {
        func current(water: SIMD2<Float>) -> Float {
            var c = Creature(body: Swimmer(plan: .firstSwimmer, head: SIMD2(200, 200), heading: SIMD2(1, 0)), brain: .firstBrain)
            let around = Surroundings(water: Array(repeating: water, count: c.body.plan.nodeCount), walls: SIMD2(400, 400))
            _ = c.step(dt: 1.0 / 60, around: around)
            return c.senses.readings.first { $0.name == "current" }!.level
        }
        XCTAssertLessThan(current(water: SIMD2(0, 15)), 0, "water flowing down comes from its left")
        XCTAssertGreaterThan(current(water: SIMD2(0, -15)), 0, "water flowing up comes from its right")
    }
}

/// "Swimmers that feel each other": a swimmer feels the nearest other on each side.
final class OthersSenseTests: XCTestCase {
    func testFeelsTheNearestOtherOnEachSide() {
        // Facing +x, so +y is the left.
        let f = Senses.feelOthers(head: SIMD2(100, 100), heading: SIMD2(1, 0),
                                  others: [SIMD2(100, 115), SIMD2(100, 140), SIMD2(130, 70), SIMD2(300, 100)])
        XCTAssertEqual(f.left, 1 - 15 / Senses.othersReach, accuracy: 1e-5, "nearest on the left wins")
        XCTAssertEqual(f.right, 1 - simd_length(SIMD2<Float>(30, -30)) / Senses.othersReach, accuracy: 1e-5)
        let alone = Senses.feelOthers(head: SIMD2(100, 100), heading: SIMD2(1, 0), others: [SIMD2(300, 300)])
        XCTAssertEqual(alone.left, 0); XCTAssertEqual(alone.right, 0)
    }

    func testABrainFromBeforeTheNewSenseActsTheSame() {
        // An old 98-weight brain gets the new senses wired to nothing.
        var rng = SplitMix64(seed: 9)
        let oldCount = 6 * (7 + 6 + 1) + 2 * (6 + 1)
        let old = (0..<oldCount).map { _ in Float.random(in: -1...1, using: &rng) }
        let new = Brain.upgraded(old)
        XCTAssertEqual(new.count, Brain.weightCount)
        XCTAssertEqual(Brain.upgraded(new), new, "today's brains are left alone")
        // Same senses (others felt or not) → same command as the old brain would give.
        var a = Brain(weights: new), b = Brain(weights: new)
        var s = Senses(); s[.scentLeft] = 0.6; s[.light] = 0.4
        var felt = s; felt[.othersLeft] = 0.9; felt[.othersRight] = 0.5
        for _ in 0..<30 { _ = a.think(s, dt: 1.0 / 60); _ = b.think(felt, dt: 1.0 / 60) }
        XCTAssertEqual(a.hidden, b.hidden, "the old brain doesn't feel the others yet")
        // Old weights all kept, in order.
        XCTAssertEqual(new.filter { $0 != 0 }, old.filter { $0 != 0 })
    }

    func testOldGenomeOpensWithTheNewSenses() throws {
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Genome.founder)) as! [String: Any]
        json["brain"] = Array(repeating: 0.5, count: 6 * (7 + 6 + 1) + 2 * (6 + 1))
        let g = try JSONDecoder().decode(Genome.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(g.brain.count, Brain.weightCount)
        json["brain"] = [0.5, 0.5]
        XCTAssertThrowsError(try JSONDecoder().decode(Genome.self, from: JSONSerialization.data(withJSONObject: json)),
                             "a broken brain is refused, not a crash later")
    }

    func testSwimmersInATankFeelEachOther() {
        var s = Ecosystem.Settings(); s.feelOthers = true
        var eco = Ecosystem(walls: SIMD2(300, 200), settings: s, seed: 4)
        let walls = SIMD2<Float>(300, 200)
        var felt: Float = 0
        for _ in 0..<600 {
            let food = eco.food
            _ = eco.step(dt: 1.0 / 30, around: { Ecosystem.stillWater(for: $0, food: food, walls: walls) })
            for l in eco.lives { felt = max(felt, l.creature.senses[.othersLeft], l.creature.senses[.othersRight]) }
        }
        XCTAssertGreaterThan(felt, 0, "some swimmer came near another")
    }

    /// The lean is a steering bias: more toward the side the other is on (+), more away (−), no difference (0).
    func testOthersLeanTellsChasersFromFleers() {
        func wired(_ w: Float) -> Brain {
            var b = Brain.blank
            b.connect(.othersLeft, toHidden: 0, w)
            b.connect(.othersRight, toHidden: 0, -w)
            b.connect(hidden: 0, to: .turn, 3)
            return b
        }
        XCTAssertGreaterThan(wired(3).othersLean, 0.5, "turns toward the side it feels the other on")
        XCTAssertLessThan(wired(-3).othersLean, -0.5, "turns away")
        XCTAssertEqual(Brain.blank.othersLean, 0, accuracy: 1e-6)
        XCTAssertEqual(Brain.firstBrain.othersLean, 0, accuracy: 1e-6, "the first brain can't feel others")
        // It is a difference between sides, not a direction. Reacting the same to a swimmer on
        // either side scores 0, however hard the turn.
        var same = Brain.blank
        same.connect(.othersLeft, toHidden: 0, 3); same.connect(.othersRight, toHidden: 0, 3)
        same.connect(hidden: 0, to: .turn, 3)
        XCTAssertEqual(same.othersLean, 0, accuracy: 1e-6)
        var sameSenses = Senses(); sameSenses[.light] = 0.5; sameSenses[.othersLeft] = 0.8
        var sameTurn: Float = 0
        for _ in 0..<30 { sameTurn = same.think(sameSenses, dt: 1.0 / 30.0).turn }
        XCTAssertGreaterThan(abs(sameTurn), 0.5 * MuscleCommand.maxTurn, "it does turn hard")
        // Always turning right (negative), but less so with the other on the left, still scores positive.
        var right = Brain.blank
        right.connect(.othersLeft, toHidden: 0, 1); right.connect(.othersRight, toHidden: 0, -1)
        right.connect(hidden: 0, to: .turn, 1)
        right.connect(hidden: 1, to: .turn, -3)
        right.connect(.light, toHidden: 1, 6)
        XCTAssertGreaterThan(right.othersLean, 0)
        func turnWith(_ b: Brain, left: Float, right r: Float) -> Float {
            var b = b; var s = Senses(); s[.light] = 0.5; s[.othersLeft] = left; s[.othersRight] = r
            var t: Float = 0
            for _ in 0..<30 { t = b.think(s, dt: 1.0 / 30.0).turn }
            return t
        }
        XCTAssertLessThan(turnWith(right, left: 0.8, right: 0), 0, "turns right with the other on its left")
        XCTAssertLessThan(turnWith(right, left: 0, right: 0.8), 0, "and with it on its right")
        // Toward means toward: with the chaser feeling a swimmer on its left, it turns left (positive).
        var b = wired(3)
        var s = Senses(); s[.othersLeft] = 0.8
        var t: Float = 0
        for _ in 0..<30 { t = b.think(s, dt: 1.0 / 30.0).turn }
        XCTAssertGreaterThan(t, 0)
        // Reading the lean doesn't disturb the brain it was read from.
        let before = b.hidden
        _ = b.othersLean
        XCTAssertEqual(b.hidden, before)
    }

    /// The long-run samples carry the hunters' and the others' lean, each from its own group;
    /// founders start deaf to others.
    func testSamplesCarryLean() {
        let deaf = Ecosystem(walls: SIMD2(192, 417), seed: 4).traitSample()
        XCTAssertEqual(deaf?.hunterLean ?? 1, 0, accuracy: 1e-6)
        XCTAssertEqual(deaf?.preyLean ?? 1, 0, accuracy: 1e-6)
        func wired(_ w: Float, turn: Float) -> Brain {
            var b = Brain.blank
            b.connect(.othersLeft, toHidden: 0, w); b.connect(.othersRight, toHidden: 0, -w)
            b.connect(hidden: 0, to: .turn, turn)
            return b
        }
        let chaser = wired(3, turn: 3), fleer = wired(-1, turn: 0.5)
        XCTAssertGreaterThan(chaser.othersLean, 0.5)
        XCTAssertLessThan(fleer.othersLean, -0.1)
        XCTAssertGreaterThan(fleer.othersLean, -0.5, "a different size from the chaser's, so a swap shows")
        var hunter = Genome.founder; hunter.hunter = 1; hunter.brain = chaser.weights
        var prey = Genome.founder; prey.brain = fleer.weights
        let eco = Ecosystem(walls: SIMD2(192, 417), founders: [hunter, prey, prey], seed: 4)
        guard let s = eco.traitSample() else { return XCTFail("no sample") }
        XCTAssertEqual(s.hunters, 1)
        XCTAssertEqual(s.hunterLean, chaser.othersLean, accuracy: 1e-5)
        XCTAssertEqual(s.preyLean, fleer.othersLean, accuracy: 1e-5)
        XCTAssertTrue(s.row.contains(String(format: "lean hunters %+.2f others %+.2f", chaser.othersLean, fleer.othersLean)), s.row)
        XCTAssertEqual(Ecosystem.meanLean([hunter, prey]), (chaser.othersLean + fleer.othersLean) / 2, accuracy: 1e-5)
        XCTAssertEqual(Ecosystem.meanLean([]), 0)
    }
}
