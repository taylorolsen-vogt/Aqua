import Foundation
import simd

// Aqua — brains and senses.
//
// A creature reads the water around it (scent at two nostrils, the glass ahead, warmth, light,
// the current across its head) and a small recurrent neural network turns that into a muscle
// command: how much to bend (steer) and how hard to beat (speed). The brain can't move the body
// itself; it only changes the muscles, and the muscles can still only push water.

/// The things a creature can sense. Each reading is roughly 0…1 (flow is −1…1).
enum Sense: Int, CaseIterable {
    /// Food scent at the left and right nostril, on a log scale.
    case scentLeft, scentRight
    /// How near the glass is, along feelers angled ahead-left and ahead-right.
    case glassLeft, glassRight
    /// Warm water at the head.
    case warmth
    /// Light from above: 1 at the surface in full sun, 0 at the floor or at night.
    case light
    /// Water moving across the head (a lateral line): positive when it comes from the right,
    /// pushing the head left.
    case flowAcross
    /// Other swimmers close by on the left and right: 1 when one touches the head, fading to 0
    /// at `Senses.othersReach`. It doesn't say who they are; a hunter and its prey feel alike.
    /// Added after the first tanks, so it sits last and older brains start deaf to it.
    case othersLeft, othersRight
}

struct Senses {
    var values = [Float](repeating: 0, count: Sense.allCases.count)
    subscript(sense: Sense) -> Float {
        get { values[sense.rawValue] }
        set { values[sense.rawValue] = newValue }
    }

    /// Scent concentrations this small or smaller read as nothing; each tenfold step above it
    /// reads about a quarter higher.
    static let faintestScent: Float = 0.0005
    /// How far ahead the glass feelers reach, in cells (about a body length).
    static let feelerReach: Float = 28
    static let feelerAngle: Float = 0.6

    /// Reads the surroundings for a body.
    static func read(_ body: Swimmer, _ around: Surroundings) -> Senses {
        var s = Senses()
        func smell(_ c: Float) -> Float { min(1, log10(1 + max(0, c) / faintestScent) / 4) }
        s[.scentLeft] = smell(around.scentLeft)
        s[.scentRight] = smell(around.scentRight)
        s[.warmth] = min(1, max(0, around.warmth))

        let head = body.position[0], ahead = body.heading
        if let walls = around.walls {
            func feel(_ angle: Float) -> Float {
                let c = cos(angle), sn = sin(angle)
                let dir = SIMD2(ahead.x * c - ahead.y * sn, ahead.x * sn + ahead.y * c)
                return max(0, 1 - distanceToGlass(from: head, along: dir, walls: walls) / feelerReach)
            }
            // Rotating by a positive angle turns toward perp(heading), the left side.
            s[.glassLeft] = feel(feelerAngle)
            s[.glassRight] = feel(-feelerAngle)
            s[.light] = min(1, max(0, 1 - head.y / walls.y)) * around.daylight
        } else {
            s[.light] = 0.5
        }
        let across = simd_dot(around.water[0] - body.velocity[0], perp(ahead))
        s[.flowAcross] = max(-1, min(1, across / 20))
        s[.othersLeft] = min(1, max(0, around.othersLeft))
        s[.othersRight] = min(1, max(0, around.othersRight))
        return s
    }

    /// How far another swimmer can be felt, in cells (about two body lengths).
    static let othersReach: Float = 60

    /// How strongly a swimmer whose head is at `head`, facing `heading`, feels the others (their
    /// head positions) on its left and right: the nearest one on each side, 1 up close, 0 at reach.
    static func feelOthers(head: SIMD2<Float>, heading: SIMD2<Float>, others: [SIMD2<Float>]) -> (left: Float, right: Float) {
        var left: Float = 0, right: Float = 0
        let side = perp(heading)
        for p in others {
            let d = p - head
            let dist = simd_length(d)
            guard dist > 1e-3, dist < othersReach else { continue }
            let near = 1 - dist / othersReach
            if simd_dot(d, side) >= 0 { left = max(left, near) } else { right = max(right, near) }
        }
        return (left, right)
    }

    /// One line of what a creature feels right now, for showing on screen.
    struct Reading: Equatable {
        var name: String
        /// 0…1, except the current, which is −1…1 (negative when it comes from the left).
        var level: Float
    }

    /// What the creature feels, in the order the screen shows it: smell at each nostril, warmth,
    /// light, the current across its head, the glass ahead on each side, and others nearby.
    var readings: [Reading] { readings(feelingOthers: true) }

    /// The same, leaving out "others, left/right" when the tank has that sense switched off
    /// (`Ecosystem.Settings.feelOthers`), so the card doesn't show two bars stuck at zero.
    func readings(feelingOthers: Bool) -> [Reading] {
        // The tank's y grows downward (the surface is y = 0) and the screen shows it that way, so
        // `perp(heading)`, which the code calls "left", is the swimmer's right as you see it. The
        // brain doesn't care (it's the same side for every sense and the turn), but the card is
        // read by a person, so here each side is named as it looks on screen, and the current's
        // sign is flipped to match (negative when it comes from the swimmer's left on screen).
        let all = [Reading(name: "smell, left", level: self[.scentRight]),
         Reading(name: "smell, right", level: self[.scentLeft]),
         Reading(name: "warmth", level: self[.warmth]),
         Reading(name: "light", level: self[.light]),
         Reading(name: "current", level: -self[.flowAcross]),
         Reading(name: "glass, left", level: self[.glassRight]),
         Reading(name: "glass, right", level: self[.glassLeft]),
         Reading(name: "others, left", level: self[.othersRight]),
         Reading(name: "others, right", level: self[.othersLeft])]
        return feelingOthers ? all : all.filter { !$0.name.hasPrefix("others") }
    }

    /// Distance from a point inside the tank to the glass, along a direction.
    static func distanceToGlass(from p: SIMD2<Float>, along d: SIMD2<Float>, walls: SIMD2<Float>) -> Float {
        var t = Float.infinity
        for k in 0..<2 where abs(d[k]) > 1e-6 {
            let wall: Float = d[k] > 0 ? walls[k] : 0
            t = min(t, max(0, (wall - p[k]) / d[k]))
        }
        return t
    }
}

/// What the world gives a creature this frame, measured where it can feel it. In the app this
/// comes back from the GPU fluid; in tests it is made up.
struct Surroundings {
    /// The water's velocity at each node of the body.
    var water: [SIMD2<Float>]
    /// Food scent at the left and right nostril.
    var scentLeft: Float = 0
    var scentRight: Float = 0
    /// Warmth at the head.
    var warmth: Float = 0
    /// How bright the sun is, 0 at night to 1 at noon; it scales the light a creature feels.
    var daylight: Float = 1
    /// The tank's size; nil for open water.
    var walls: SIMD2<Float>?
    /// Other swimmers nearby on the left and right (see `Senses.feelOthers`).
    var othersLeft: Float = 0
    var othersRight: Float = 0
}

/// A small recurrent network: senses → hidden neurons (which also feed back into themselves) →
/// two outputs, turn and drive. Hidden neurons respond smoothly with a time constant, so the
/// brain has a short memory and doesn't twitch with every wriggle of the head.
///
/// All of its connection strengths sit in one flat list, `weights`, so a genome can carry them.
struct Brain {
    static let inputCount = Sense.allCases.count
    static let hiddenCount = 6
    static let outputCount = 2
    /// Weights per hidden neuron: one per sense, one per hidden neuron, and a bias.
    static let hiddenFanIn = inputCount + hiddenCount + 1
    /// Weights per output: one per hidden neuron and a bias.
    static let outputFanIn = hiddenCount + 1
    static let weightCount = hiddenCount * hiddenFanIn + outputCount * outputFanIn
    /// How quickly a hidden neuron follows its input, in seconds.
    static let timeConstant: Float = 0.25

    enum Output: Int { case turn, drive }

    var weights: [Float]
    private(set) var hidden: [Float]

    init(weights: [Float]) {
        precondition(weights.count == Self.weightCount, "a brain needs \(Self.weightCount) weights")
        self.weights = weights
        hidden = Array(repeating: 0, count: Self.hiddenCount)
    }

    /// A brain with every connection at zero: it holds straight and beats at half strength.
    /// Brains saved before the swimmers could feel each other had 7 senses. This gives such a
    /// brain's weights the new layout, with the new senses wired to nothing, so the swimmer acts
    /// as before until mutation connects them. Weights already in today's layout come back as they are.
    static func upgraded(_ w: [Float]) -> [Float] {
        let oldInputs = 7
        let oldCount = hiddenCount * (oldInputs + hiddenCount + 1) + outputCount * outputFanIn
        guard w.count == oldCount, oldCount != weightCount else { return w }
        var out: [Float] = []
        for h in 0..<hiddenCount {
            let base = h * (oldInputs + hiddenCount + 1)
            out += w[base..<base + oldInputs]
            out += Array(repeating: 0, count: inputCount - oldInputs)
            out += w[base + oldInputs..<base + oldInputs + hiddenCount + 1]
        }
        out += w[(hiddenCount * (oldInputs + hiddenCount + 1))...]
        return out
    }

    /// Whether weight `i` connects one of the "others, left/right" senses to a hidden neuron.
    /// While the tank has that sense off, mutation leaves these alone without rolling any dice,
    /// so a tank's random stream is exactly what it was before the sense existed.
    static func feelsOthers(weight i: Int) -> Bool {
        guard i < hiddenCount * hiddenFanIn else { return false }
        let k = i % hiddenFanIn
        return k == Sense.othersLeft.rawValue || k == Sense.othersRight.rawValue
    }

    static var blank: Brain { Brain(weights: Array(repeating: 0, count: weightCount)) }

    static func random<G: RandomNumberGenerator>(scale: Float = 1, using rng: inout G) -> Brain {
        Brain(weights: (0..<weightCount).map { _ in Float.random(in: -scale...scale, using: &rng) })
    }

    // MARK: Wiring by hand

    private static func hiddenIndex(_ h: Int, _ k: Int) -> Int { h * hiddenFanIn + k }
    private static func outputIndex(_ o: Output, _ k: Int) -> Int { hiddenCount * hiddenFanIn + o.rawValue * outputFanIn + k }

    mutating func connect(_ sense: Sense, toHidden h: Int, _ w: Float) { weights[Self.hiddenIndex(h, sense.rawValue)] = w }
    mutating func connect(hidden from: Int, toHidden h: Int, _ w: Float) { weights[Self.hiddenIndex(h, Self.inputCount + from)] = w }
    mutating func setBias(hidden h: Int, _ w: Float) { weights[Self.hiddenIndex(h, Self.hiddenFanIn - 1)] = w }
    mutating func connect(hidden h: Int, to o: Output, _ w: Float) { weights[Self.outputIndex(o, h)] = w }
    mutating func setBias(_ o: Output, _ w: Float) { weights[Self.outputIndex(o, Self.outputFanIn - 1)] = w }

    /// The first brain, wired by hand (evolution takes over in milestone 4). Three neurons:
    /// - **steer:** turns toward the stronger-smelling nostril and away from the nearer glass;
    /// - **wall:** when the glass is close on both sides, turns left anyway so it doesn't
    ///   stall nose-first against it;
    /// - **cruise:** keeps the muscles beating.
    static var firstBrain: Brain {
        var b = Brain.blank
        let steer = 0, wall = 1, cruise = 2
        b.connect(.scentLeft, toHidden: steer, 40)
        b.connect(.scentRight, toHidden: steer, -40)
        b.connect(.glassLeft, toHidden: steer, -5)
        b.connect(.glassRight, toHidden: steer, 5)
        b.connect(hidden: steer, toHidden: steer, 0.3)
        b.connect(hidden: steer, to: .turn, 2.5)

        b.connect(.glassLeft, toHidden: wall, 3)
        b.connect(.glassRight, toHidden: wall, 3)
        b.setBias(hidden: wall, -2.2)
        b.connect(hidden: wall, to: .turn, 1.5)
        // At rest the wall neuron sits near −1; cancel that so open water means no turn.
        b.setBias(.turn, 1.5 * -tanh(-2.2))

        b.setBias(hidden: cruise, 2)
        b.connect(hidden: cruise, to: .drive, 3)
        return b
    }

    // MARK: Thinking

    /// One step of thought: `dt` seconds of senses in, a muscle command out.
    mutating func think(_ senses: Senses, dt: Float) -> MuscleCommand {
        let x = senses.values
        let rate = min(1, dt / Self.timeConstant)
        var next = hidden
        for h in 0..<Self.hiddenCount {
            let base = h * Self.hiddenFanIn
            var sum = weights[base + Self.hiddenFanIn - 1]
            for i in 0..<Self.inputCount { sum += weights[base + i] * x[i] }
            for j in 0..<Self.hiddenCount { sum += weights[base + Self.inputCount + j] * hidden[j] }
            next[h] += rate * (tanh(sum) - hidden[h])
        }
        hidden = next
        return MuscleCommand(turn: MuscleCommand.maxTurn * tanh(output(.turn)),
                             drive: 1 / (1 + exp(-output(.drive))))
    }

    /// A steering bias: how much more this brain turns toward the side it feels another swimmer
    /// on than away from it. Measured on a fresh copy in plain open water (half light, nothing
    /// else felt): a second of a swimmer close on the left, then the same on the right, and half
    /// the difference between the two turns, scaled by the hardest turn. Positive leans toward
    /// the other, negative away, up to ±1. It is a difference, not a direction: a brain that
    /// always turns right but harder with the other on its left still scores positive, and one
    /// that reacts just as hard to a swimmer on either side scores 0, as does one that ignores
    /// others. It says what the brain would do, not what the tank lets it do, so it can be read
    /// for every swimmer at once.
    var othersLean: Float {
        func turn(left: Float, right: Float) -> Float {
            var b = Brain(weights: weights)
            var s = Senses()
            s[.light] = 0.5
            s[.othersLeft] = left; s[.othersRight] = right
            var t: Float = 0
            for _ in 0..<30 { t = b.think(s, dt: 1.0 / 30.0).turn }
            return t
        }
        let lean = (turn(left: 0.8, right: 0) - turn(left: 0, right: 0.8)) / 2 / MuscleCommand.maxTurn
        return max(-1, min(1, lean))
    }

    private func output(_ o: Output) -> Float {
        let base = Self.outputIndex(o, 0)
        var sum = weights[base + Self.hiddenCount]
        for h in 0..<Self.hiddenCount { sum += weights[base + h] * hidden[h] }
        return sum
    }
}

/// A body with a brain.
struct Creature {
    var body: Swimmer
    var brain: Brain
    private(set) var senses = Senses()
    /// Senses cut off for an experiment: they read zero.
    var numbed: Set<Sense> = []

    /// Where the creature needs the world measured: every node (for the water), then the left
    /// and right nostrils (for scent).
    var samplePoints: [SIMD2<Float>] {
        let n = body.nostrils
        return body.position + [n.left, n.right]
    }

    /// Senses, thinks, then moves. Returns the push the body gave the water at each node.
    mutating func step(dt: Float, around: Surroundings) -> [SIMD2<Float>] {
        senses = Senses.read(body, around)
        for s in numbed { senses[s] = 0 }
        body.command = brain.think(senses, dt: dt)
        return body.step(dt: dt, water: around.water, walls: around.walls)
    }
}
