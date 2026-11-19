import Foundation
import simd

/// A short memory of where the swimmers have been: every few seconds of tank time it notes
/// each swimmer's head, and keeps the last hour or so. Not saved; it starts fresh with the app.
struct TrailLog {
    struct Mark { var time: Float; var at: [Int: SIMD2<Float>] }
    var interval: Float = 20
    var keepFor: Float = 3600
    private(set) var marks: [Mark] = []

    /// Notes the swimmers' heads if `interval` has passed since the last note.
    mutating func note(time: Float, heads: [(id: Int, at: SIMD2<Float>)]) {
        if let last = marks.last, time - last.time < interval { return }
        marks.append(Mark(time: time, at: Dictionary(heads.map { ($0.id, $0.at) }, uniquingKeysWith: { a, _ in a })))
        while let first = marks.first, time - first.time > keepFor { marks.removeFirst() }
    }

    /// One swimmer's path, oldest first, from the last `seconds` of tank time.
    func path(of id: Int, now: Float, seconds: Float) -> [SIMD2<Float>] {
        marks.filter { now - $0.time <= seconds }.compactMap { $0.at[id] }
    }

    /// Everyone who left a mark in the last `seconds`.
    func swimmers(now: Float, seconds: Float) -> [Int] {
        Set(marks.filter { now - $0.time <= seconds }.flatMap { $0.at.keys }).sorted()
    }
}
