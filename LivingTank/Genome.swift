import Foundation
import simd

// Aqua — genomes.
//
// Everything that makes one creature different from another is in its genome: the shape of its
// body (how wide it is at each node, which is also how big its fins are), how its muscles beat,
// its colour, and every connection strength in its brain. A child's genome is its parent's with
// a few small random changes. Nothing else is passed on; what the creature does with that body
// and brain is up to the water.

struct Genome: Codable, Equatable {
    /// Every body has this many nodes for now. (Growing or losing segments comes later.)
    static let nodeCount = 14

    /// Half the body's width at each node, head first, in cells.
    var halfWidth: [Float]
    /// Muscle beats per second.
    var frequency: Float
    /// How many waves fit along the body at once.
    var waves: Float
    /// Largest joint bend, at the tail, in radians.
    var amplitude: Float
    /// Body colour, 0…1 around the colour wheel. It does nothing; it lets you see family lines.
    var hue: Float
    /// The brain's connection strengths, in `Brain`'s order.
    var brain: [Float]

    /// Gene ranges. Widths and rates outside these would break the physics or the tank.
    static let widthRange: ClosedRange<Float> = 0.4...3.2
    static let frequencyRange: ClosedRange<Float> = 0.4...3.0
    static let wavesRange: ClosedRange<Float> = 0.3...1.8
    static let amplitudeRange: ClosedRange<Float> = 0.08...0.7
    static let weightLimit: Float = 60

    /// The first creature's genome: milestone 2's body and milestone 3's hand-wired brain.
    static var founder: Genome {
        let plan = BodyPlan.firstSwimmer
        return Genome(halfWidth: plan.halfWidth, frequency: plan.frequency, waves: plan.waves,
                      amplitude: plan.amplitude, hue: 0.07, brain: Brain.firstBrain.weights)
    }

    var plan: BodyPlan {
        BodyPlan(halfWidth: halfWidth, frequency: frequency, waves: waves, amplitude: amplitude)
    }

    func makeBrain() -> Brain { Brain(weights: brain) }

    /// How strongly genes change from parent to child.
    struct Mutation {
        /// Chance that any one body gene changes.
        var bodyChance: Float = 0.15
        /// Typical size of a body change, as a fraction of the gene's value.
        var bodySize: Float = 0.08
        /// Chance that any one brain connection changes. At 0.06 (about six of the 98 per child)
        /// a single generation could wreck a brain, and a tank of ~10 couldn't weed the damage out
        /// fast enough: after an hour its creatures foraged worse than the founder. At 0.02 they
        /// forage better than it (EvolutionTests, AQUA.md 2026-11-07).
        var brainChance: Float = 0.02
        /// Typical size of a brain change: this much, plus this fraction of the weight.
        var brainSize: Float = 0.4
        var brainRelative: Float = 0.1
        /// Typical drift of the colour, so related creatures look alike.
        var hueDrift: Float = 0.015
    }

    /// A child's genome: this one with a few small random changes.
    func mutated<G: RandomNumberGenerator>(_ m: Mutation = Mutation(), using rng: inout G) -> Genome {
        var g = self
        func chance(_ p: Float) -> Bool { Float.random(in: 0..<1, using: &rng) < p }
        func scaled(_ v: Float, _ range: ClosedRange<Float>) -> Float {
            guard chance(m.bodyChance) else { return v }
            return clamp(v * exp(m.bodySize * gaussian(using: &rng)), range)
        }
        g.halfWidth = halfWidth.map { scaled($0, Self.widthRange) }
        g.frequency = scaled(frequency, Self.frequencyRange)
        g.amplitude = scaled(amplitude, Self.amplitudeRange)
        if chance(m.bodyChance) {
            g.waves = clamp(waves + m.bodySize * waves * gaussian(using: &rng), Self.wavesRange)
        }
        g.hue = hue + m.hueDrift * gaussian(using: &rng)
        g.hue -= floor(g.hue)
        g.brain = brain.map { w in
            guard chance(m.brainChance) else { return w }
            let size = m.brainSize + m.brainRelative * abs(w)
            return clamp(w + size * gaussian(using: &rng), -Self.weightLimit...Self.weightLimit)
        }
        return g
    }

    /// How different two genomes are: the average relative change per body gene plus the
    /// average change per brain connection. 0 for identical genomes.
    func difference(from other: Genome) -> Float {
        var body: Float = 0
        for (a, b) in zip(halfWidth, other.halfWidth) { body += abs(log(a / b)) }
        body += abs(log(frequency / other.frequency)) + abs(log(amplitude / other.amplitude))
        body += abs(waves - other.waves) / max(waves, other.waves)
        body /= Float(halfWidth.count + 3)
        var mind: Float = 0
        for (a, b) in zip(brain, other.brain) { mind += abs(a - b) }
        mind /= Float(max(1, brain.count))
        return body + mind
    }
}

// MARK: - Random numbers

/// A small, fast random number generator that gives the same numbers for the same seed, so a
/// tank's history can be replayed and a test gives the same result every time.
struct SplitMix64: RandomNumberGenerator, Codable {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// A normally distributed number with mean 0 and spread 1 (Box–Muller).
func gaussian<G: RandomNumberGenerator>(using rng: inout G) -> Float {
    let u = Float.random(in: Float.ulpOfOne..<1, using: &rng)
    let v = Float.random(in: 0..<1, using: &rng)
    return sqrt(-2 * log(u)) * cos(2 * .pi * v)
}

@inline(__always) func clamp(_ v: Float, _ r: ClosedRange<Float>) -> Float { min(max(v, r.lowerBound), r.upperBound) }
