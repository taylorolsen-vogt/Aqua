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
    /// Births, starvations and deaths of old age since the previous sample.
    var born = 0, starved = 0, oldAge = 0
    /// Swimmers alive with the hunter gene switched on, and swimmers eaten by one since the previous sample.
    var hunters = 0, eatenByHunters = 0
    var meanHunter: Float = 0

    var row: String {
        String(format: "%7.1f h  pop %2d  gen %3d  lines %d  width %.2f  tail %.2f  beat %.2f/s  waves %.2f  bend %.2f  drift %.2f  born %d  starved %d  old %d  hunters %d  eaten %d  gene %.3f",
               hours, population, generation, linesAlive, bodyHalfWidth, tailHalfWidth, frequency, waves, amplitude, distanceFromFounder, born, starved, oldAge, hunters, eatenByHunters, meanHunter)
    }
}

extension Ecosystem {
    /// The averages over everyone alive right now, or nil if nobody is.
    func traitSample(since: Float = 0) -> TraitSample? {
        let genomes = lives.map(\.genome)
        guard !genomes.isEmpty else { return nil }
        let n = Float(genomes.count)
        func mean(_ f: (Genome) -> Float) -> Float { genomes.reduce(0) { $0 + f($1) } / n }
        let founder = Genome.founder
        let recent = record.values
        let born = recent.filter { $0.born > since * 3600 }.count
        let starved = recent.filter { ($0.died ?? 0) > since * 3600 && $0.cause == .starved }.count
        let oldAge = recent.filter { ($0.died ?? 0) > since * 3600 && $0.cause == .oldAge }.count
        var sample = TraitSample(
            hours: time / 3600, population: population, generation: highestGeneration,
            linesAlive: Set(lives.map { self.founder(of: $0.id) }).count,
            tailHalfWidth: mean { $0.halfWidth.suffix(3).reduce(0, +) / 3 },
            bodyHalfWidth: mean { $0.halfWidth.reduce(0, +) / Float($0.halfWidth.count) },
            frequency: mean(\.frequency), waves: mean(\.waves), amplitude: mean(\.amplitude),
            distanceFromFounder: mean { $0.difference(from: founder) })
        sample.hunters = lives.filter { $0.genome.hunter >= settings.huntAt }.count
        sample.eatenByHunters = recent.filter { ($0.died ?? 0) > since * 3600 && $0.cause == .eaten }.count
        sample.meanHunter = mean(\.hunter)
        sample.born = born; sample.starved = starved; sample.oldAge = oldAge
        return sample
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
                if let s = traitSample(since: next - sampleHours) { samples.append(s); onSample(s) }
                next += sampleHours
            }
        }
        return samples
    }
}
