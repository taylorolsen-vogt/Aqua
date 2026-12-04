import Foundation
import simd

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
    /// How much body width differs between the swimmers alive at this moment (standard deviation).
    /// If it is tiny, the seasons have nothing to choose between.
    var bodySpread: Float = 0
    var frequency: Float          // beats per second
    var waves: Float
    var amplitude: Float
    var distanceFromFounder: Float
    /// Births, starvations and deaths of old age since the previous sample.
    var born = 0, starved = 0, oldAge = 0
    /// Swimmers alive with the hunter gene switched on, and swimmers eaten by one since the previous sample.
    var hunters = 0, eatenByHunters = 0
    var meanHunter: Float = 0
    /// Mean swimming speed and mean vertical position (0 top … 1 bottom) by day (sun above half) and by night, over the window.
    var daySpeed: Float = 0, nightSpeed: Float = 0, dayHeight: Float = 0, nightHeight: Float = 0
    /// The season at the moment of the sample (empty when seasons are off).
    var season = ""
    /// Hunters' and the others' mean steering bias at a swimmer beside them (`Brain.othersLean`):
    /// above 0 they turn more toward the side it's on than away, below 0 the reverse. 0 when the
    /// side makes no difference, or when the group is empty.
    var hunterLean: Float = 0, preyLean: Float = 0

    var row: String {
        String(format: "%7.1f h  pop %2d  gen %3d  lines %d  width %.2f ±%.3f  tail %.2f  beat %.2f/s  waves %.2f  bend %.2f  drift %.2f  born %d  starved %d  old %d  hunters %d  eaten %d  gene %.3f  speed day %.2f night %.2f  height day %.2f night %.2f  season %@  lean hunters %+.2f others %+.2f",
               hours, population, generation, linesAlive, bodyHalfWidth, bodySpread, tailHalfWidth, frequency, waves, amplitude, distanceFromFounder, born, starved, oldAge, hunters, eatenByHunters, meanHunter, daySpeed, nightSpeed, dayHeight, nightHeight, season, hunterLean, preyLean)
    }
}

/// How the tank looked in one season, averaged over the samples taken in it.
struct SeasonAverage {
    var season: String
    var samples: Int
    var population: Float
    var hunters: Float
    var born: Float, starved: Float
    /// Mean body width, tail width and beat rate, to see whether bodies differ by season.
    var width: Float, tail: Float, beat: Float
    /// Mean of the samples' width spread.
    var spread: Float = 0
}

extension Array where Element == TraitSample {
    /// Samples grouped by season, in spring, summer, autumn, winter order (seasons with no sample are left out).
    var bySeason: [SeasonAverage] {
        ["spring", "summer", "autumn", "winter"].compactMap { name in
            let g = filter { $0.season == name }
            guard !g.isEmpty else { return nil }
            let n = Float(g.count)
            return SeasonAverage(season: name, samples: g.count,
                                 population: Float(g.reduce(0) { $0 + $1.population }) / n,
                                 hunters: Float(g.reduce(0) { $0 + $1.hunters }) / n,
                                 born: Float(g.reduce(0) { $0 + $1.born }) / n,
                                 starved: Float(g.reduce(0) { $0 + $1.starved }) / n,
                                 width: g.reduce(0) { $0 + $1.bodyHalfWidth } / n,
                                 tail: g.reduce(0) { $0 + $1.tailHalfWidth } / n,
                                 beat: g.reduce(0) { $0 + $1.frequency } / n,
                                 spread: g.reduce(0) { $0 + $1.bodySpread } / n)
        }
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
        let widths = genomes.map { $0.halfWidth.reduce(0, +) / Float($0.halfWidth.count) }
        let w = widths.reduce(0, +) / n
        sample.bodySpread = (widths.reduce(0) { $0 + ($1 - w) * ($1 - w) } / n).squareRoot()
        sample.hunters = lives.filter { $0.genome.hunter >= settings.huntAt }.count
        sample.eatenByHunters = recent.filter { ($0.died ?? 0) > since * 3600 && $0.cause == .eaten }.count
        sample.meanHunter = mean(\.hunter)
        let isHunter = { (l: Life) in l.genome.hunter >= self.settings.huntAt }
        sample.hunterLean = Ecosystem.meanLean(lives.filter(isHunter).map(\.genome))
        sample.preyLean = Ecosystem.meanLean(lives.filter { !isHunter($0) }.map(\.genome))
        sample.season = seasonName
        sample.born = born; sample.starved = starved; sample.oldAge = oldAge
        return sample
    }

    /// The mean `Brain.othersLean` of these swimmers' brains, 0 for none.
    static func meanLean(_ group: [Genome]) -> Float {
        guard !group.isEmpty else { return 0 }
        return group.reduce(0) { $0 + Brain(weights: $1.brain).othersLean } / Float(group.count)
    }

    /// Runs `hours` of tank time in still water, sampling every `sampleHours`. Stops early if
    /// everyone dies (the last sample then has population 0 and is not included).
    mutating func longRun(hours: Float, sampleHours: Float, dt: Float = 1.0 / 30.0,
                         onSample: (TraitSample) -> Void = { _ in }) -> [TraitSample] {
        var samples: [TraitSample] = []
        if let s = traitSample() { samples.append(s); onSample(s) }
        var next = sampleHours
        var day = (n: 0, speed: Float(0), height: Float(0)), night = day
        while time / 3600 < hours && population > 0 {
            runInStillWater(seconds: 60, dt: dt)
            for l in lives {
                let b = l.creature.body
                let speed = simd_length(b.momentum / b.totalMass), height = b.centre.y / max(1, walls.y)
                if sunlight > 0.5 { day.n += 1; day.speed += speed; day.height += height }
                else { night.n += 1; night.speed += speed; night.height += height }
            }
            if time / 3600 >= next {
                if var s = traitSample(since: next - sampleHours) {
                    s.daySpeed = day.speed / Float(max(1, day.n)); s.dayHeight = day.height / Float(max(1, day.n))
                    s.nightSpeed = night.speed / Float(max(1, night.n)); s.nightHeight = night.height / Float(max(1, night.n))
                    day = (0, 0, 0); night = day
                    samples.append(s); onSample(s) }
                next += sampleHours
            }
        }
        return samples
    }
}
