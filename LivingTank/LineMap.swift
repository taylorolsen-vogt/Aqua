import Foundation
import simd

/// Where each family line spends its time: the tank cut into a coarse grid, and for each line
/// (keyed by its founder's id) the swimmer-seconds its members have spent in every cell.
/// y = 0 is the surface, y = walls.y the floor.
struct LineMap: Codable {
    static let columns = 3
    static let rows = 4
    /// The heater on the floor wanders from side to side: its centre sways between these
    /// fractions of the tank's width (the tank's water uses the same numbers).
    static let heaterCentre: Float = 0.3
    static let heaterSway: Float = 0.08
    /// The floor cells the heater passes over (left and middle with a 3-column grid).
    static let heaterCells: [Int] = {
        let lo = Int((heaterCentre - heaterSway) * Float(columns))
        let hi = min(columns - 1, Int((heaterCentre + heaterSway) * Float(columns)))
        return (lo...hi).map { (rows - 1) * columns + $0 }
    }()
    /// Founder id → swimmer-seconds per cell, row by row from the surface down.
    private(set) var time: [Int: [Float]] = [:]

    init() {}

    /// Reading a save: a line whose map doesn't have exactly one entry per cell (a damaged or
    /// differently shaped save) is dropped, so it can't break the swimmer card later.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try c.decodeIfPresent([Int: [Float]].self, forKey: .time) ?? [:]
        time = raw.filter { $0.value.count == Self.columns * Self.rows && $0.value.allSatisfy { $0.isFinite && $0 >= 0 } }
    }

    static func cell(of p: SIMD2<Float>, walls: SIMD2<Float>) -> Int {
        let c = min(columns - 1, max(0, Int(p.x / walls.x * Float(columns))))
        let r = min(rows - 1, max(0, Int(p.y / walls.y * Float(rows))))
        return r * columns + c
    }

    mutating func add(founder: Int, at p: SIMD2<Float>, walls: SIMD2<Float>, seconds: Float) {
        time[founder, default: Array(repeating: 0, count: Self.columns * Self.rows)][Self.cell(of: p, walls: walls)] += seconds
    }

    /// Share of the line's time spent in each cell (adds up to 1), or nil if it hasn't been seen.
    func shares(founder: Int) -> [Float]? {
        guard let t = time[founder] else { return nil }
        let total = t.reduce(0, +)
        return total > 0 ? t.map { $0 / total } : nil
    }

    /// Where the line spends its time, in plain words: "near the surface, on the right",
    /// "on the floor, by the heater", "all over the tank". Nil if it hasn't been seen yet.
    func describe(founder: Int) -> String? {
        guard let s = shares(founder: founder) else { return nil }
        let rowShare = (0..<Self.rows).map { r in (0..<Self.columns).reduce(Float(0)) { $0 + s[r * Self.columns + $1] } }
        let colShare = (0..<Self.columns).map { c in (0..<Self.rows).reduce(Float(0)) { $0 + s[$1 * Self.columns + c] } }
        // A band counts when it holds well over its fair share of the time.
        let topBand = rowShare[0], floorBand = rowShare[Self.rows - 1]
        let middle = rowShare[1..<(Self.rows - 1)].reduce(0, +)
        let fairRow = 1 / Float(Self.rows), fairCol = 1 / Float(Self.columns)
        var depth: String?
        if topBand >= 2 * fairRow, topBand >= floorBand { depth = "near the surface" }
        else if floorBand >= 2 * fairRow { depth = "on the floor" }
        else if middle >= 0.75 { depth = "in the middle depths" }
        var side: String?
        if let (c, share) = colShare.enumerated().max(by: { $0.1 < $1.1 }).map({ ($0.0, $0.1) }), share >= 1.6 * fairCol {
            side = c == 0 ? "on the left" : c == Self.columns - 1 ? "on the right" : "in the middle"
        }
        // The floor cells the heater passes over: most of the floor time spent there.
        let heater = Self.heaterCells.reduce(Float(0)) { $0 + s[$1] }
        if depth == "on the floor", heater >= 0.8 * floorBand, heater >= 0.25 { return "on the floor, by the heater" }
        switch (depth, side) {
        case let (d?, s?): return d == "in the middle depths" && s == "in the middle" ? "in the middle of the tank" : "\(d), \(s)"
        case let (d?, nil): return d
        case let (nil, s?): return "all depths, \(s)"
        default: return "all over the tank"
        }
    }
}
