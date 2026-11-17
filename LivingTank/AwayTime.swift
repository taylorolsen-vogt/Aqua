import Foundation

/// What happened in the tank while nobody was looking.
struct AwaySummary: Equatable {
    var seconds: Float
    var born = 0
    var starved = 0
    var diedOfOldAge = 0
    var eatenByOthers = 0
    var aliveBefore = 0
    var aliveAfter = 0
    var generationBefore = 0
    var generationAfter = 0
    /// Number of the creature who now has the most descendants alive, if anyone is alive.
    var dominantLine: Int?

    var died: Int { starved + diedOfOldAge + eatenByOthers }
    var diedOut: Bool { aliveAfter == 0 }

    /// A few plain sentences for the "while you were away" card.
    var text: String {
        let span = seconds >= 3600 ? String(format: "%.1f hours", seconds / 3600)
                 : seconds >= 120 ? String(format: "%.0f minutes", seconds / 60)
                 : String(format: "%.0f seconds", seconds)
        if diedOut { return "In \(span) away, the last creature died. \(died) died in all." }
        var s = "In \(span) away: \(born) born, \(died) died (\(starved) starved, \(diedOfOldAge) of old age\(eatenByOthers > 0 ? ", \(eatenByOthers) eaten" : "")). "
        s += "\(aliveAfter) alive now, \(aliveAfter >= aliveBefore ? "up" : "down") from \(aliveBefore)."
        if generationAfter > generationBefore { s += " Now generation \(generationAfter)." }
        return s
    }
}

extension Ecosystem {
    /// Runs the tank forward while the app was closed, in still water (the GPU water can't run
    /// unwatched), in 1/30 s steps (1/20 s made the bodies fly apart: everyone died in 2 steps). Capped at `maxSeconds`; the
    /// summary reports what was actually simulated.
    mutating func catchUp(seconds: Float, maxSeconds: Float = 3600, dt: Float = 1.0 / 30.0,
                          progress: ((Float) -> Void)? = nil) -> AwaySummary {
        let span = min(max(seconds, 0), maxSeconds)
        var summary = AwaySummary(seconds: span)
        summary.aliveBefore = population
        summary.generationBefore = lives.map(\.generation).max() ?? 0
        let steps = Int(span / dt)
        let every = max(1, steps / 100)
        for index in 0..<steps {
            if let progress, index % every == 0 { progress(Float(index) / Float(max(steps, 1))) }
            let (food, walls) = (self.food, self.walls)
            _ = step(dt: dt, around: { [sun = sunlight] in Ecosystem.stillWater(for: $0, food: food, walls: walls, daylight: sun) })
            for event in events {
                switch event {
                case .born: summary.born += 1
                case .died(_, let cause):
                    switch cause {
                    case .starved: summary.starved += 1
                    case .oldAge: summary.diedOfOldAge += 1
                    case .eaten: summary.eatenByOthers += 1
                    }
                case .ate, .bitten, .visitor: break
                }
            }
            if lives.isEmpty { break }
        }
        summary.aliveAfter = population
        summary.generationAfter = lives.map(\.generation).max() ?? 0
        summary.dominantLine = FamilyTree(record: record).lineages
            .filter { $0.living > 0 }.max { $0.living < $1.living }?.founder
        return summary
    }
}
