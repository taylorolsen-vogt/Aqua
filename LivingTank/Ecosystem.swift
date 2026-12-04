import Foundation
import simd

// Aqua — a closed tank of living things.
//
// The tank holds a fixed amount of nutrient, and it is always somewhere:
// - **dissolved** in the water;
// - in **algae**, which grows from the dissolved nutrient where there is light (near the
//   surface), then slowly sinks;
// - in **creatures**: in their bodies, and as the energy they have stored.
// A creature gets energy only by eating algae. Living costs it energy all the time (more for a
// bigger body), and swimming costs it the work its muscles actually do, so a creature that beats
// hard pays for it. Spent energy goes back into the water as dissolved nutrient. A creature with
// enough energy splits off a child, paying for the child's body and its first energy; the child's
// genome is its own with small random changes. A creature that runs out of energy, or grows old,
// dies, and its body dissolves back into the water. Algae that nobody eats rots and dissolves too.
//
// Nothing is created or lost, so the population can't grow without limit; whether it survives is
// up to how well the creatures find food.

/// A piece of food: it sinks, rides the current, and gives off scent until it is eaten or rots.
struct Pellet: Codable {
    var position: SIMD2<Float>
    let dropped: Float
    /// Nutrient it holds; the creature that eats it gains this much energy.
    let energy: Float
    /// Cells per second, downward, in still water.
    var sinkSpeed: Float = Pellet.sinkSpeed

    static let sinkSpeed: Float = 2.5
    /// Algae is nearly as light as water: it drifts down slowly.
    static let algaeSinkSpeed: Float = 0.8
    /// Scent given to the water each frame.
    static let scent: Float = 0.05
    /// How close the mouth must come to eat it, in cells.
    static let biteReach: Float = 3
}

/// One creature living in the tank, with what it needs for its life and its family record.
struct Life {
    let id: Int
    /// The creature it split from; nil for the first ones put in the tank.
    let parent: Int?
    let generation: Int
    let genome: Genome
    let born: Float
    var creature: Creature
    /// Energy stored, in nutrient units.
    var energy: Float
    /// Nutrient locked in its body; returned to the water when it dies.
    let body: Float
    var eaten = 0
    var children = 0
    /// Tank time of this creature's last bite on another swimmer (for the flash in the drawing); not saved.
    var lastBite: Float = -1000
    /// Muscle work already paid for.
    fileprivate var workPaid: Float = 0

    func age(at time: Float) -> Float { time - born }
    var mouth: SIMD2<Float> {
        let b = creature.body
        return b.position[0] + b.heading * b.plan.halfWidth[0]
    }
}

/// A line in the family record: who was born when, to whom, and how they died.
struct LifeRecord: Codable {
    enum Death: String, Codable { case starved, oldAge, eaten }
    let id: Int
    let parent: Int?
    let generation: Int
    let genome: Genome
    let born: Float
    var died: Float?
    var cause: Death?
    var eaten = 0
    var children = 0
    /// The hunter that ate this creature, when `cause` is `.eaten` (older saves have none).
    var killer: Int?
    /// When it first ate algae (older saves have none), so its story can show its first meal.
    var firstMeal: Float?
}

struct Ecosystem {
    struct Settings {
        /// All the nutrient in the tank, in every form. Never changes.
        var totalNutrient: Float = 1700
        /// Nutrient in a body, per unit of body mass (one cell of water weighs 1).
        var bodyPerMass: Float = 1
        /// Energy spent each second just to be alive, per unit of body nutrient.
        var restingCost: Float = 0.004
        /// Energy spent per unit of muscle work. At full beat the first swimmer does ~190,000
        /// units of work a second, so this makes swimming hard cost ~0.6 a second.
        var workCost: Float = 3.2e-6
        /// Extra cost of swimming in the dark, as a fraction of `workCost` at full night (0 at noon),
        /// so resting at night can pay. 12 h with no such reason showed no day/night difference (AQUA.md).
        var nightWorkExtra: Float = 0.1
        /// The most energy a creature can store; it won't eat a pellet it has no room for.
        var maxEnergy: Float = 110
        /// A creature with this much energy, old enough, splits off a child.
        var breedAt: Float = 90
        /// Energy a child starts with (on top of its body), paid by the parent.
        var childEnergy: Float = 25
        /// Age before a creature can breed, and the age at which it dies, in seconds.
        var maturity: Float = 25
        var lifespan: Float = 300
        /// Nutrient in one algae pellet.
        var pelletEnergy: Float = 10
        /// Fraction of the dissolved nutrient that algae takes up each second.
        var growthRate: Float = 0.014
        /// Most algae pellets in the water at once (light and space run out). This is what makes
        /// food scarce: at 40, algae piled up to the cap whenever nobody ate it, and creatures with
        /// blocked noses lived by bumping into it. At 20 they die out in the GPU tank while
        /// creatures that can smell keep going, so smell is under selection (AQUA.md, 2026-11-07).
        var maxFood = 20
        /// Length of one day in seconds; 0 keeps the light steady. The light swings between dusk-dark
        /// and bright, but averages 1, so a day grows as much algae as a steady light would.
        var dayLength: Float = 900
        /// How far the light swings from its average (0 = steady, 1 = fully dark at midnight).
        var dayDepth: Float = 0.35
        /// Length of one season cycle ("year") in seconds; 0 turns seasons off. Over a year the algae's
        /// growth swells and shrinks around its average, so food is plentiful in summer, thin in winter.
        var yearLength: Float = 21600
        /// How far the growth swings from its average over a year (0 = no seasons).
        var seasonDepth: Float = 0.25
        /// Extra resting cost in winter, for a founder-sized body, as a fraction of the normal one at
        /// the coldest moment; bigger bodies pay more than in proportion, smaller ones less. 0 = off.
        /// Lines last by luck, not by body (AQUA.md, 2026-12-01), so this gives a trait something to win.
        var winterChill: Float = 0
        /// A winter pull on body size that doesn't thin the tank: at the coldest moment a body's
        /// resting cost changes by `winterPull × (body / founder body − 1)`, so bigger-than-founder
        /// bodies pay more, smaller ones pay less, and a founder-sized one pays the same. 0 = off.
        /// (Chill 3–4 over 24 h mostly emptied winter without moving bodies; AQUA.md, 2026-12-02.)
        var winterPull: Float = 0
        /// Algae nobody eats rots and dissolves after this many seconds.
        var foodRots: Float = 120
        /// How many creatures to start with, and how much energy each starts with.
        var founders = 8
        var founderEnergy: Float = 40
        var mutation = Genome.Mutation()
        /// If fewer than this many creatures are alive, a stranger (a slightly changed copy of the
        /// original founder) swims in, at most one per `strangerEvery` seconds, paid for from the
        /// dissolved nutrient. 0 turns it off. A single family line left alone drifted until the
        /// month-long run died out at 228 h (AQUA.md, 2026-11-09); a stranger is a new line.
        var strangersBelow = 0
        /// A creature whose hunter gene is at least this bites; above 1 turns hunting off.
        var huntAt: Float = 0.5
        /// A hunter can only take prey whose body is under this fraction of its own.
        var preyRatio: Float = 0.95
        /// Also take a swimmer of any size as long as it is not a hunter itself. Body size is fixed
        /// by the genome, so with the size rule alone 12 h of tank time gave one bite (AQUA.md).
        var huntsPeers = true
        /// Extra resting cost of being a hunter, as a fraction of the normal one (big jaws, a hungry body).
        /// 1.0 let hunters take over (11 of 11 by 1 h); 3.0 gives rising and falling hunter waves (AQUA.md, 2026-11-18).
        var hunterUpkeep: Float = 3.0
        /// A hunter may also eat another hunter whose energy is under this fraction of its own
        /// (the weak and hungry first), so the gene always carries a risk. 0 turns it off.
        /// Without it every swimmer became a hunter and bites stopped (AQUA.md, 6 h run).
        var cannibalRatio: Float = 0
        /// Hunters leave the tank alone when this few swimmers or fewer are alive, so hunting
        /// cannot wipe the tank out (a 6 h run with cannibalism ended with nobody alive at 4.5 h).
        var huntFloor = 6
        /// Fraction of a victim's body and energy the hunter keeps; the rest dissolves.
        var biteEfficiency: Float = 0.6
        /// Seconds a hunter must digest before it can bite again, so hunting cannot pay without limit
        /// (upkeep alone left every swimmer a hunter after 6 h, AQUA.md).
        var biteCooldown: Float = 120
        /// How close any part of a hunter's body (not just its mouth) must get to a victim's body:
        /// a hunter grabs what it bumps into. With the mouth alone, 12 h of tank time gave one bite.
        var huntReach: Float = 4
        /// Seconds after a stranger, visitor or guest arrives (a creature with no parent) during which
        /// hunters leave it alone, so a new line gets a chance to build up. 0 = no protection.
        var newcomerGrace: Float = 0
        /// Swimmers feel others nearby (`Sense.othersLeft/Right`). Off, the sense reads 0, the
        /// "others" connections never mutate and brains act as before. On since 2026-12-04: over
        /// five one-hour tanks, "every swimmer a hunter" came up no more often with it than without
        /// (hunter waves rise and fall either way; AQUA.md).
        var feelOthers = true
        /// `mutation`, with the "others" connections free to change only if the sense is on.
        var brainMutation: Genome.Mutation { var m = mutation; m.othersSense = feelOthers; return m }
        var strangerEvery: Float = 600
        /// If no hunter is alive and at least 7 swimmers are, a hunter stranger swims in, at most one per
        /// this many seconds (0 = never). Hunters otherwise arise only by mutation, about 5 h in, so
        /// a tank saved before the founder hunter existed (or one whose hunters died out) never showed one.
        var hunterVisitEvery: Float = 0
        /// Seconds of tank time after which one hunter visitor swims in, once, if the tank is steady
        /// (at least `huntFloor + 2` alive) and no hunter is alive. 0 = never.
        /// Hunters otherwise take ~5 h to arise by mutation, so a phone tank may never show one.
        var hunterVisitorAfter: Float = 0
    }

    enum Event {
        case born(id: Int, parent: Int)
        case died(id: Int, cause: LifeRecord.Death)
        case ate(id: Int)
        /// A hunter bit another swimmer here (for the drawing: a cloud of blood in the water).
        case bitten(at: SIMD2<Float>)
        /// The hunter visitor has just swum in.
        case visitor
    }

    let settings: Settings
    let walls: SIMD2<Float>
    var lives: [Life] = []
    private(set) var food: [Pellet] = []
    private(set) var dissolved: Float
    /// The clock is kept in Double: a Float stops counting 1/30 s steps once it passes 2^20 s
    /// (291 h), which froze the tank's time and ended the month-long runs there.
    private var clock: Double = 0
    var time: Float { Float(clock) }
    /// Everyone who has ever lived here, by id.
    private(set) var record: [Int: LifeRecord] = [:]
    /// What happened in the last step.
    private(set) var events: [Event] = []
    /// How many times the last swimmer died since this tank was made or opened (not saved). A
    /// stranger can arrive in the same step, so the population alone can hide a die-out.
    private(set) var emptied = 0
    /// Where each family line has spent its time since the tank was opened (not saved yet).
    private(set) var lineMap = LineMap()
    private var lineMapDue: Float = 0
    private var rng: SplitMix64
    private var nextID = 1
    private var lastStranger: Float = -1e9
    private var lastHunterVisit: Float = -1e9
    private var visitorSent = false
    /// Algae growth carried over until it adds up to a whole pellet.
    private var growing: Float = 0
    /// Applied to every creature as it is made, for experiments (numbing a sense, taking the
    /// water away).
    private let prepare: ((inout Creature) -> Void)?

    /// A tank of `walls` cells with `settings.founders` creatures, each a slightly different copy
    /// of `founder`, and the rest of the nutrient dissolved in the water.
    init(walls: SIMD2<Float>, settings: Settings = Settings(), founder: Genome = .founder, seed: UInt64 = 1,
         prepare: ((inout Creature) -> Void)? = nil) {
        let m = settings.brainMutation
        self.init(walls: walls, settings: settings, count: settings.founders, seed: seed, prepare: prepare) { k, rng in
            var g = founder.mutated(m, using: &rng)
            // Looks only: spread the founders around the colour wheel with different markings, so
            // the first family lines are told apart at a glance. Uses the index, not the random
            // stream, so the simulation itself is unchanged.
            let f = Float(k)
            g.hue = (g.hue + f * 0.137).truncatingRemainder(dividingBy: 1)
            g.stripes = k % 3 == 0 ? 0.6 : (k % 3 == 1 ? 0.0 : g.stripes)
            g.spots = k % 3 == 1 ? 0.6 : 0.0
            g.accent = [0.12, -0.2, 0.3, -0.08][k % 4]
            // One founder is a hunter from the start, so a bite can be seen in the first hour
            // (otherwise hunters appeared only after ~5 h of tank time). Index, not the random stream.
            if k == 3 { g.hunter = 0.6 }
            return g
        }
    }

    /// A tank started with exactly these genomes, unchanged (for experiments that put different
    /// kinds of creature side by side). `settings.founders` is ignored.
    init(walls: SIMD2<Float>, settings: Settings = Settings(), founders: [Genome], seed: UInt64 = 1,
         prepare: ((inout Creature) -> Void)? = nil) {
        self.init(walls: walls, settings: settings, count: founders.count, seed: seed, prepare: prepare) { k, _ in
            founders[k]
        }
    }

    private init(walls: SIMD2<Float>, settings: Settings, count: Int, seed: UInt64,
                 prepare: ((inout Creature) -> Void)?, genome: (Int, inout SplitMix64) -> Genome) {
        self.settings = settings
        self.walls = walls
        self.prepare = prepare
        rng = SplitMix64(seed: seed)
        dissolved = settings.totalNutrient
        for k in 0..<count {
            let genome = genome(k, &rng)
            let margin = Float(Genome.nodeCount) * 2 + 6
            let head = SIMD2(Float.random(in: margin...(walls.x - margin), using: &rng),
                             Float.random(in: margin...(walls.y - margin), using: &rng))
            let angle = Float.random(in: 0..<(2 * .pi), using: &rng)
            let life = makeLife(genome: genome, parent: nil, generation: 0, head: head,
                                heading: SIMD2(cos(angle), sin(angle)), energy: settings.founderEnergy)
            guard dissolved >= life.body + life.energy else { break }
            dissolved -= life.body + life.energy
            add(life)
        }
    }

    // MARK: Accounts

    var population: Int { lives.count }
    var foodNutrient: Float { food.reduce(0) { $0 + $1.energy } }
    var livingNutrient: Float { lives.reduce(0) { $0 + $1.body + $1.energy } }
    /// Every form of nutrient added up. Should always equal `settings.totalNutrient`.
    var totalNutrient: Float { dissolved + foodNutrient + livingNutrient }
    var highestGeneration: Int { lives.map(\.generation).max() ?? 0 }

    /// The first creature of `id`'s family line: the one put in the tank that it descends from.
    func founder(of id: Int) -> Int? {
        var r = record[id]
        while let p = r?.parent { r = record[p] }
        return r?.id
    }

    // MARK: Changes from outside

    /// A tap drops food there: algae gathered from the nutrient dissolved in the water, so the
    /// tank stays closed. Does nothing if there isn't enough dissolved nutrient.
    @discardableResult
    mutating func dropFood(at p: SIMD2<Float>) -> Bool {
        guard dissolved >= settings.pelletEnergy else { return false }
        if food.count >= settings.maxFood { rot(food.removeFirst()) }
        dissolved -= settings.pelletEnergy
        food.append(Pellet(position: p, dropped: time, energy: settings.pelletEnergy))
        return true
    }

    /// A line about the swimmer nearest `p` (within about 60 cells), or nil: its line's name,
    /// generation, age, and whether it hunts.
    func describeSwimmer(near p: SIMD2<Float>) -> String? {
        guard let id = swimmer(near: p) else { return nil }
        return describeSwimmer(id: id)
    }

    /// The id of the swimmer whose head is nearest `p` (within about 60 cells), or nil.
    func swimmer(near p: SIMD2<Float>) -> Int? {
        var best: (Int, Float)?
        for l in lives {
            let d = simd_distance(l.creature.body.position[0], p)
            if d < 60, d < (best?.1 ?? .infinity) { best = (l.id, d) }
        }
        return best?.0
    }

    /// How a swimmer's life ended, in plain words, or nil while it's alive (or unknown):
    /// "Starved at 6 min old, after 2 children".
    func fate(of id: Int) -> String? {
        guard let r = record[id], let died = r.died, let cause = r.cause else { return nil }
        let mins = Int((died - r.born) / 60)
        let age = mins >= 120 ? "\(mins / 60) h old" : mins == 0 ? "under a minute old" : "\(mins) min old"
        let how: String
        switch cause {
        case .starved: how = "Starved"
        case .oldAge: how = "Died of old age"
        case .eaten:
            let by = r.killer.flatMap { founder(of: $0) }.map { " by the \(FamilyTree.displayName(forFounder: $0)) line" } ?? ""
            how = "Eaten\(by)"
        }
        let kids = r.children == 0 ? "no children" : r.children == 1 ? "1 child" : "\(r.children) children"
        return "\(how) at \(age), after \(kids)"
    }

    /// What became of a followed swimmer over time away, given how many children it had before:
    /// "Your swimmer is still here, and had 2 children.", "Your swimmer starved at 6 min old, after 2 children."
    /// or "Your swimmer was eaten by the Nona line at 3 min old, after 3 children."
    func whileAway(of id: Int, childrenBefore: Int) -> String? {
        guard let r = record[id] else { return nil }
        if let fate = fate(of: id) {
            let how = fate.prefix(1).lowercased() + fate.dropFirst()
            return "Your swimmer " + (r.cause == .eaten ? "was " : "") + how + "."
        }
        let new = r.children - childrenBefore
        return new <= 0 ? "Your swimmer is still here."
             : "Your swimmer is still here, and had \(new == 1 ? "a child" : "\(new) children")."
    }

    /// A line about one living swimmer: its line's name, generation, age, and whether it hunts.
    func describeSwimmer(id: Int) -> String? {
        guard let l = lives.first(where: { $0.id == id }) else { return nil }
        let line = founder(of: l.id).map { FamilyTree.displayName(forFounder: $0) } ?? "?"
        let mins = Int(l.age(at: time) / 60)
        let age = mins >= 120 ? "\(mins / 60) h old" : mins == 0 ? "under a minute old" : "\(mins) min old"
        let hunts = l.genome.hunter >= settings.huntAt ? " · hunter" : ""
        return "\(line) line · generation \(l.generation) · \(age)\(hunts)\(l.eaten > 0 ? " · ate \(l.eaten)" : "")"
    }

    // MARK: Day and night

    /// How bright it is now, from 1 - dayDepth (night) to 1 + dayDepth (noon), averaging 1. The tank
    /// starts at dawn (the light is average and rising).
    var daylight: Float { daylight(at: time) }
    func daylight(at t: Float) -> Float {
        guard settings.dayLength > 0 else { return 1 }
        return 1 + settings.dayDepth * sin(2 * .pi * t / settings.dayLength)
    }
    /// 0 (night) to 1 (noon): the look of the water.
    var brightness: Float { (daylight - (1 - settings.dayDepth)) / max(0.001, 2 * settings.dayDepth) }

    /// What creatures feel as the sun: full when the light is steady, otherwise the day's brightness.
    var sunlight: Float { settings.dayLength > 0 ? brightness : 1 }

    // MARK: Seasons

    /// How strongly the algae grows now compared with its average: 1 ± seasonDepth. The tank starts
    /// in spring (average and rising), peaks in summer, and is thinnest in winter.
    func seasonFactor(at t: Float) -> Float {
        guard settings.yearLength > 0 else { return 1 }
        return 1 + settings.seasonDepth * sin(2 * .pi * t / settings.yearLength)
    }
    var seasonFactor: Float { seasonFactor(at: time) }
    /// 0 outside winter, rising to 1 at the coldest moment (0 when seasons are off).
    var winterness: Float { winterness(at: time) }
    func winterness(at t: Float) -> Float {
        guard settings.yearLength > 0, settings.seasonDepth > 0 else { return 0 }
        return min(1, max(0, (1 - seasonFactor(at: t)) / settings.seasonDepth))
    }
    /// Body mass of the original founder, the yardstick for "big" and "small".
    static let founderBody: Float = Swimmer(plan: Genome.founder.plan, head: .zero, heading: SIMD2(1, 0)).totalMass
    /// How much the winter cold adds to a body's resting cost now (1 = none).
    func chillFactor(body: Float, at t: Float? = nil) -> Float {
        let w = winterness(at: t ?? time), ratio = body / Ecosystem.founderBody
        return max(0.25, 1 + settings.winterChill * w * ratio + settings.winterPull * w * (ratio - 1))
    }
    /// "spring", "summer", "autumn" or "winter" (empty when seasons are off).
    var seasonName: String { seasonName(at: time) }
    func seasonName(at t: Float) -> String {
        guard settings.yearLength > 0 else { return "" }
        let q = Int(((t / settings.yearLength).truncatingRemainder(dividingBy: 1)) * 4)
        return ["spring", "summer", "autumn", "winter"][min(3, max(0, q))]
    }

    // MARK: Time

    /// One step of life. `around` tells each creature what the water is like where it is;
    /// `waterAtFood` is the water's velocity at each pellet (in `food` order; zero if it doesn't
    /// line up). Returns the push each creature gave the water, by id, node by node.
    mutating func step(dt: Float, around: (Life) -> Surroundings, waterAtFood: [SIMD2<Float>] = []) -> [Int: [SIMD2<Float>]] {
        clock += Double(dt)
        events = []
        moveFood(dt: dt, water: waterAtFood)
        growAlgae(dt: dt)

        var pushes: [Int: [SIMD2<Float>]] = [:]
        var newborn: [Life] = []
        var dead: [(Int, LifeRecord.Death)] = []
        let heads = settings.feelOthers ? lives.map { $0.creature.body.position[0] } : []
        for i in lives.indices {
            var life = lives[i]
            var here = around(life)
            if settings.feelOthers {
                var others = heads
                others.remove(at: i)
                (here.othersLeft, here.othersRight) = Senses.feelOthers(head: heads[i], heading: life.creature.body.heading, others: others)
            }
            pushes[life.id] = life.creature.step(dt: dt, around: here)

            // Pay for being alive and for the muscles' work.
            let work = life.creature.body.muscleWork
            let upkeep = settings.restingCost * (1 + (life.genome.hunter >= settings.huntAt ? settings.hunterUpkeep : 0))
            let chill = chillFactor(body: life.body)
            let bill = upkeep * chill * life.body * dt + settings.workCost * (1 + settings.nightWorkExtra * (1 - sunlight)) * (work - life.workPaid)
            life.workPaid = work
            let paid = min(bill, life.energy)
            life.energy -= paid
            dissolved += paid

            eat(&life)

            if life.energy <= 0 {
                dead.append((life.id, .starved))
            } else if life.age(at: time) >= settings.lifespan {
                dead.append((life.id, .oldAge))
            } else if let child = breed(&life) {
                newborn.append(child)
            }
            lives[i] = life
        }
        hunt(into: &dead)
        for (id, cause) in dead { die(id, cause) }
        for child in newborn { add(child) }
        admitStranger()
        admitHunterVisitor()
        noteWhereLinesAre(dt: dt)
        return pushes
    }

    private mutating func moveFood(dt: Float, water: [SIMD2<Float>]) {
        let flow = water.count == food.count ? water : Array(repeating: .zero, count: food.count)
        for i in food.indices {
            let p = food[i].position + (flow[i] + SIMD2(0, food[i].sinkSpeed)) * dt
            food[i].position = simd_clamp(p, SIMD2(2, 2), walls - 2)
        }
        let (fresh, old) = food.reduce(into: ([Pellet](), [Pellet]())) { split, pellet in
            if time - pellet.dropped < settings.foodRots { split.0.append(pellet) } else { split.1.append(pellet) }
        }
        food = fresh
        old.forEach { rot($0) }
    }

    private mutating func rot(_ pellet: Pellet) { dissolved += pellet.energy }

    /// Light turns dissolved nutrient into algae near the surface.
    private mutating func growAlgae(dt: Float) {
        guard food.count < settings.maxFood else { growing = 0; return }
        growing += settings.growthRate * dissolved * daylight * seasonFactor * dt
        while growing >= settings.pelletEnergy, dissolved >= settings.pelletEnergy, food.count < settings.maxFood {
            growing -= settings.pelletEnergy
            dissolved -= settings.pelletEnergy
            // More light, more algae: most of it grows in the top tenth of the tank.
            let depth = Float.random(in: 0..<1, using: &rng)
            let p = SIMD2(Float.random(in: (walls.x * 0.06)...(walls.x * 0.94), using: &rng),
                          walls.y * (0.03 + 0.3 * depth * depth))
            food.append(Pellet(position: p, dropped: time, energy: settings.pelletEnergy, sinkSpeed: Pellet.algaeSinkSpeed))
        }
    }

    /// Hunters bite a smaller swimmer whose body they touch with their mouth. The hunter keeps
    /// part of the victim's body and energy (as much as it has room for); the rest dissolves, so
    /// nutrient is still conserved.
    private mutating func hunt(into dead: inout [(Int, LifeRecord.Death)]) {
        guard settings.huntAt <= 1 else { return }
        var alive = lives.count - dead.count
        for i in lives.indices where lives[i].genome.hunter >= settings.huntAt && lives[i].energy > 0
            && time - lives[i].lastBite >= settings.biteCooldown {
            guard alive > settings.huntFloor else { break }
            let mouth = lives[i].mouth
            guard let j = lives.indices.first(where: { j in
                j != i && (lives[j].body < lives[i].body * settings.preyRatio
                    || (settings.huntsPeers && (lives[j].genome.hunter < settings.huntAt
                        || lives[j].energy < lives[i].energy * settings.cannibalRatio)))
                    && !dead.contains { $0.0 == lives[j].id }
                    && !isProtected(lives[j].id)
                    && lives[j].creature.body.position.contains { p in
                        lives[i].creature.body.position.contains { simd_distance($0, p) < settings.huntReach } || simd_distance(p, mouth) < settings.huntReach }
            }) else { continue }
            let prey = lives[j]
            let room = settings.maxEnergy - lives[i].energy
            let gain = min(room, (prey.body + prey.energy) * settings.biteEfficiency)
            lives[i].energy += gain
            dissolved -= gain      // `die` returns all of the victim's nutrient to the water
            lives[i].eaten += 1
            lives[i].lastBite = time
            record[lives[i].id]?.eaten += 1
            record[prey.id]?.killer = lives[i].id
            dead.append((prey.id, .eaten))
            events.append(.bitten(at: prey.creature.body.position[0]))
            alive -= 1
        }
    }

    /// A newcomer (no parent) still within its grace period cannot be bitten.
    private func isProtected(_ id: Int) -> Bool {
        guard settings.newcomerGrace > 0, let r = record[id], r.parent == nil else { return false }
        return time - r.born < settings.newcomerGrace
    }

    /// A creature eats a pellet at its mouth if it has room for all of it.
    private mutating func eat(_ life: inout Life) {
        let mouth = life.mouth, room = settings.maxEnergy - life.energy
        guard let k = food.firstIndex(where: { $0.energy <= room && simd_distance($0.position, mouth) < Pellet.biteReach })
        else { return }
        life.energy += food.remove(at: k).energy
        life.eaten += 1
        record[life.id]?.eaten += 1
        let now = time
        if record[life.id]?.firstMeal == nil { record[life.id]?.firstMeal = now }
        events.append(.ate(id: life.id))
    }

    /// A creature with energy to spare splits off a child just behind itself.
    private mutating func breed(_ parent: inout Life) -> Life? {
        guard parent.energy >= settings.breedAt, parent.age(at: time) >= settings.maturity else { return nil }
        let genome = parent.genome.mutated(settings.brainMutation, using: &rng)
        let tail = parent.creature.body.position[Genome.nodeCount - 1]
        let place = simd_clamp(tail, SIMD2(repeating: 4), walls - 4)
        // Head away from the middle of the tank, so the new body trails into open water.
        var away = place - walls / 2
        away = simd_length(away) > 1e-3 ? simd_normalize(away) : SIMD2(1, 0)
        let a = Float.random(in: -0.8...0.8, using: &rng)
        let heading = SIMD2(away.x * cos(a) - away.y * sin(a), away.x * sin(a) + away.y * cos(a))
        let child = makeLife(genome: genome, parent: parent.id, generation: parent.generation + 1,
                             head: place, heading: heading, energy: settings.childEnergy)
        guard parent.energy - child.body - child.energy > 0 else { return nil }
        parent.energy -= child.body + child.energy
        parent.children += 1
        record[parent.id]?.children += 1
        events.append(.born(id: child.id, parent: parent.id))
        return child
    }

    /// When the tank runs low, a new founder-like creature arrives from outside.
    private mutating func admitStranger() {
        // An empty tank is the worst case: no waiting for the usual gap between strangers.
        guard lives.count < settings.strangersBelow, lives.isEmpty || time - lastStranger >= settings.strangerEvery else { return }
        let genome = Genome.founder.mutated(settings.brainMutation, using: &rng)
        let margin = Float(Genome.nodeCount) * 2 + 6
        let head = SIMD2(Float.random(in: margin...(walls.x - margin), using: &rng),
                         Float.random(in: margin...(walls.y - margin), using: &rng))
        let angle = Float.random(in: 0..<(2 * .pi), using: &rng)
        let life = makeLife(genome: genome, parent: nil, generation: 0, head: head,
                            heading: SIMD2(cos(angle), sin(angle)), energy: settings.founderEnergy)
        guard dissolved >= life.body + life.energy else { return }
        dissolved -= life.body + life.energy
        lastStranger = time
        add(life)
    }

    /// A tank with no hunter in it gets a visiting one, paid for from the dissolved nutrient: once when
    /// the tank is steady (see `hunterVisitorAfter`), and now and then after that (see `hunterVisitEvery`).
    private mutating func admitHunterVisitor() {
        guard settings.huntAt <= 1, !lives.contains(where: { $0.genome.hunter >= settings.huntAt }) else { return }
        let firstVisit = settings.hunterVisitorAfter > 0 && !visitorSent && time >= settings.hunterVisitorAfter
            && lives.count >= settings.huntFloor + 2
        let repeatVisit = settings.hunterVisitEvery > 0 && lives.count > settings.huntFloor
            && time - lastHunterVisit >= settings.hunterVisitEvery
        guard firstVisit || repeatVisit else { return }
        var genome = Genome.founder.mutated(settings.brainMutation, using: &rng)
        genome.hunter = 1
        let margin = Float(Genome.nodeCount) * 2 + 6
        let head = SIMD2(Float.random(in: margin...(walls.x - margin), using: &rng),
                         Float.random(in: margin...(walls.y - margin), using: &rng))
        let angle = Float.random(in: 0..<(2 * .pi), using: &rng)
        let life = makeLife(genome: genome, parent: nil, generation: 0, head: head,
                            heading: SIMD2(cos(angle), sin(angle)), energy: settings.founderEnergy)
        guard dissolved >= life.body + life.energy else { return }
        dissolved -= life.body + life.energy
        visitorSent = true
        lastHunterVisit = time
        add(life)
        events.append(.visitor)
    }

    /// Friends' swimmers arriving beside the ones already here: each is a new founder of its own line,
    /// paid for from the dissolved nutrient, so the tank stays balanced. Returns the new founders' ids
    /// (fewer than asked if the tank can't afford them all).
    @discardableResult
    mutating func addGuests(_ genomes: [Genome]) -> [Int] {
        var ids: [Int] = []
        let margin = Float(Genome.nodeCount) * 2 + 6
        for genome in genomes {
            let head = SIMD2(Float.random(in: margin...(walls.x - margin), using: &rng),
                             Float.random(in: margin...(walls.y - margin), using: &rng))
            let angle = Float.random(in: 0..<(2 * .pi), using: &rng)
            let life = makeLife(genome: genome, parent: nil, generation: 0, head: head,
                                heading: SIMD2(cos(angle), sin(angle)), energy: settings.founderEnergy)
            guard dissolved >= life.body + life.energy else { break }
            dissolved -= life.body + life.energy
            add(life)
            ids.append(life.id)
        }
        return ids
    }

    /// Once a second of tank time, adds where every swimmer is to its line's map.
    private mutating func noteWhereLinesAre(dt: Float) {
        lineMapDue += dt
        guard lineMapDue >= 1 else { return }
        let seconds = lineMapDue
        lineMapDue = 0
        for l in lives {
            guard let f = founder(of: l.id) else { continue }
            lineMap.add(founder: f, at: l.creature.body.centre, walls: walls, seconds: seconds)
        }
    }

    private mutating func die(_ id: Int, _ cause: LifeRecord.Death) {
        guard let i = lives.firstIndex(where: { $0.id == id }) else { return }
        let life = lives.remove(at: i)
        dissolved += life.body + life.energy
        let now = time
        record[id]?.died = now
        record[id]?.cause = cause
        events.append(.died(id: id, cause: cause))
        if lives.isEmpty { emptied += 1 }
    }

    private mutating func makeLife(genome: Genome, parent: Int?, generation: Int, head: SIMD2<Float>,
                                   heading: SIMD2<Float>, energy: Float) -> Life {
        let body = Swimmer(plan: genome.plan, head: head, heading: heading)
        var creature = Creature(body: body, brain: genome.makeBrain())
        prepare?(&creature)
        let life = Life(id: nextID, parent: parent, generation: generation, genome: genome, born: time,
                        creature: creature,
                        energy: energy, body: body.totalMass * settings.bodyPerMass)
        nextID += 1
        return life
    }

    private mutating func add(_ life: Life) {
        lives.append(life)
        record[life.id] = LifeRecord(id: life.id, parent: life.parent, generation: life.generation,
                                     genome: life.genome, born: life.born)
    }
}

// MARK: - Still water

extension Ecosystem {
    /// Senses in a stand-in for the GPU fluid, for tests and fast runs: the water is still, and
    /// each pellet's scent spreads as a smooth hump about `scentSpread` cells wide.
    static func stillWater(for life: Life, food: [Pellet], walls: SIMD2<Float>, scentSpread: Float = 40, daylight: Float = 1) -> Surroundings {
        let nose = life.creature.body.nostrils
        let k = 1 / (2 * scentSpread * scentSpread)
        func scent(_ p: SIMD2<Float>) -> Float {
            food.reduce(0) { $0 + exp(-simd_distance_squared(p, $1.position) * k) }
        }
        return Surroundings(water: Array(repeating: .zero, count: life.creature.body.plan.nodeCount),
                            scentLeft: scent(nose.left), scentRight: scent(nose.right), daylight: daylight, walls: walls)
    }

    /// Runs the tank in still water for `seconds`, calling `every` once a simulated second.
    mutating func runInStillWater(seconds: Float, dt: Float = 1.0 / 60.0, every: ((Ecosystem) -> Void)? = nil) {
        let steps = Int(seconds / dt)
        let perSecond = Int((1 / dt).rounded())
        for k in 0..<steps {
            let (food, walls) = (self.food, self.walls)
            _ = step(dt: dt, around: { [sun = sunlight] in Ecosystem.stillWater(for: $0, food: food, walls: walls, daylight: sun) })
            if (k + 1) % perSecond == 0 { every?(self) }
        }
    }
}

// MARK: - Saving

/// What the tank needs written down to carry on after the app closes: the family record, the
/// food, the nutrient accounts, and each living creature's place, energy and age. A body is
/// rebuilt from its genome and laid out straight, and its brain's short-term memory starts
/// empty, so a restored creature may wriggle differently for a second; nothing else changes.
struct SavedTank: Codable {
    struct Alive: Codable {
        var id: Int
        var head: SIMD2<Float>
        var heading: SIMD2<Float>
        var energy: Float
    }
    var walls: SIMD2<Float>
    var time: Float
    var dissolved: Float
    var growing: Float
    var nextID: Int
    var rng: SplitMix64
    var record: [Int: LifeRecord]
    var food: [Pellet]
    var alive: [Alive]
    /// When it was saved, seconds since 1970.
    var savedAt: Double
    /// The swimmer being followed when it was saved, if any (missing in older saves).
    var followed: Int? = nil
    /// Where each family line has spent its time (missing in older saves).
    var lineMap: LineMap? = nil
}

extension Ecosystem {
    func saved(at date: Date = Date(), followed: Int? = nil) -> SavedTank {
        SavedTank(walls: walls, time: time, dissolved: dissolved, growing: growing, nextID: nextID,
                  rng: rng, record: record, food: food,
                  alive: lives.map { SavedTank.Alive(id: $0.id, head: $0.creature.body.position[0],
                                                     heading: $0.creature.body.heading, energy: $0.energy) },
                  savedAt: date.timeIntervalSince1970, followed: followed, lineMap: lineMap)
    }

    /// The tank as it was saved. Returns nil if the save doesn't fit (a different tank size).
    init?(restoring s: SavedTank, settings: Settings = Settings(), prepare: ((inout Creature) -> Void)? = nil) {
        self.settings = settings
        walls = s.walls
        self.prepare = prepare
        rng = s.rng
        dissolved = s.dissolved
        clock = Double(s.time)
        growing = s.growing
        nextID = s.nextID
        record = s.record
        food = s.food
        lineMap = s.lineMap ?? LineMap()
        for a in s.alive {
            guard let r = s.record[a.id], r.died == nil else { return nil }
            let body = Swimmer(plan: r.genome.plan, head: a.head, heading: a.heading)
            var creature = Creature(body: body, brain: r.genome.makeBrain())
            prepare?(&creature)
            var life = Life(id: r.id, parent: r.parent, generation: r.generation, genome: r.genome,
                            born: r.born, creature: creature, energy: a.energy,
                            body: body.totalMass * settings.bodyPerMass)
            life.eaten = r.eaten
            life.children = r.children
            lives.append(life)
        }
    }
}
