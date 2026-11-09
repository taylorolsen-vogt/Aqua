import Foundation

// Aqua — the long-run report.
//
// Samples the living creatures' bodies and swimming habits at regular moments of a long
// simulated run, so we can say how the swimmers changed (and whether the tank held).

struct TraitSample {
    var hours: Float
    var population: Int
    var generation: Int
    var linesAlive: Int
    var tailHalfWidth: Float      // mean of the last three nodes
    var bodyHalfWidth: Float      // mean of all nodes
    var frequency: Float          // beats per second
    var waves: Float
    var amplitude: Float
    var distanceFromFounder: Float

    var row: String {
        String(format: "%7.1f h  pop %2d  gen %3d  lines %d  width %.2f  tail %.2f  beat %.2f/s  waves %.2f  bend %.2f  drift %.2f",
               hours, population, generation, linesAlive, bodyHalfWidth, tailHalfWidth, frequency, waves, amplitude, distanceFromFounder)
    }
}

extension Ecosystem {
    /// The averages over everyone alive right now, or nil if nobody is.
    func traitSample() -> TraitSample? {
        let genomes = lives.map(\.genome)
        guard !genomes.isEmpty else { return nil }
        let n = Float(genomes.count)
        func mean(_ f: (Genome) -> Float) -> Float { genomes.reduce(0) { $0 + f($1) } / n }
        let founder = Genome.founder
        return TraitSample(
            hours: time / 3600, population: population, generation: highestGeneration,
            linesAlive: Set(lives.map { self.founder(of: $0.id) }).count,
            tailHalfWidth: mean { $0.halfWidth.suffix(3).reduce(0, +) / 3 },
            bodyHalfWidth: mean { $0.halfWidth.reduce(0, +) / Float($0.halfWidth.count) },
            frequency: mean(\.frequency), waves: mean(\.waves), amplitude: mean(\.amplitude),
            distanceFromFounder: mean { $0.difference(from: founder) })
    }

    /// Runs `hours` of tank time in still water, sampling every `sampleHours`. Stops early if
    /// everyone dies (the last sample then has population 0 and is not included).
    mutating func longRun(hours: Float, sampleHours: Float, dt: Float = 1.0 / 30.0,
                         onSample: (TraitSample) -> Void = { _ in }) -> [TraitSample] {
        var samples: [TraitSample] = []
        if let s = traitSample() { samples.append(s); onSample(s) }
        var next = sampleHours
        while time / 3600 < hours && population > 0 {
            runInStillWater(seconds: 60, dt: dt)
            if time / 3600 >= next {
                if let s = traitSample() { samples.append(s); onSample(s) }
                next += sampleHours
            }
        }
        return samples
    }
}
