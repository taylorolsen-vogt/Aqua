import Foundation

// The record, milestone 5, first piece: the family tree as plain data. It reads the tank's
// `record` (everyone who ever lived) and gives back named lineages and a drawing order for the
// tree. It changes nothing in the tank, and it has no screen yet.

struct FamilyTree {
    /// One line of descent: a founder and everyone who came from it.
    struct Lineage {
        let founder: Int
        let name: String
        /// Everyone ever born into this line, founder included.
        var members = 0
        var living = 0
        var deepestGeneration = 0
        /// When the last member died; nil while anyone is alive.
        var extinctAt: Float?
        /// When the founder was born.
        var startedAt: Float = 0
        /// How long the line lasted: until it died out, or until `now` if it still lives.
        func lasted(now: Float) -> Float { (extinctAt ?? now) - startedAt }
        var isExtinct: Bool { living == 0 }
    }

    /// One creature's place in the drawing: column = generation, row = order down the page.
    struct Node {
        let id: Int
        let parent: Int?
        let generation: Int
        let row: Int
        let alive: Bool
    }

    /// The raw record, kept so the screen can show a creature's details.
    let record: [Int: LifeRecord]
    let lineages: [Lineage]
    /// Every creature in drawing order: each founder's line is a block, depth first, with
    /// children in birth order, so a parent sits directly above its first child.
    let nodes: [Node]

    init(record: [Int: LifeRecord]) {
        self.record = record
        var kids: [Int: [Int]] = [:]
        var founders: [Int] = []
        for r in record.values.sorted(by: { $0.id < $1.id }) {
            if let p = r.parent, record[p] != nil { kids[p, default: []].append(r.id) } else { founders.append(r.id) }
        }
        var lineages: [Lineage] = []
        var nodes: [Node] = []
        for f in founders {
            var line = Lineage(founder: f, name: FamilyTree.displayName(forFounder: f))
            var lastDeath: Float = 0
            line.startedAt = record[f]?.born ?? 0
            var stack = [f]
            while let id = stack.popLast() {
                guard let r = record[id] else { continue }
                nodes.append(Node(id: id, parent: r.parent, generation: r.generation, row: nodes.count, alive: r.died == nil))
                line.members += 1
                line.deepestGeneration = max(line.deepestGeneration, r.generation)
                if let d = r.died { lastDeath = max(lastDeath, d) } else { line.living += 1 }
                // Reversed, so the earliest-born child is popped first.
                stack.append(contentsOf: (kids[id] ?? []).reversed())
            }
            if line.living == 0 { line.extinctAt = lastDeath }
            lineages.append(line)
        }
        self.lineages = lineages
        self.nodes = nodes
    }

    /// A pronounceable name that depends only on the founder's number, so a line keeps its name
    /// for as long as the tank lives.
    static func name(forFounder id: Int) -> String {
        let onsets = ["Ka", "Lu", "Mi", "No", "Ra", "Se", "Ti", "Vo", "Ya", "Zo", "Be", "Da"]
        let middles = ["l", "n", "r", "s", "m", "th", "v", "k"]
        let ends = ["a", "o", "is", "en", "ar", "ia", "um", "y"]
        // Spread neighbouring ids apart so founders 1, 2, 3 don't read alike.
        var h = UInt64(truncatingIfNeeded: id) &* 0x9E37_79B9_7F4A_7C15
        h ^= h >> 29
        func pick(_ a: [String]) -> String { defer { h /= 7 }; return a[Int(h % UInt64(a.count))] }
        return pick(onsets) + pick(middles) + pick(ends)
    }

    /// The name shown for a line: the one Taylor gave it, else the generated one.
    static func displayName(forFounder id: Int) -> String {
        LineageNames.custom(forFounder: id) ?? name(forFounder: id)
    }

    /// The tree as it stood at time `t`: only creatures already born, and anyone who died after
    /// `t` counts as alive then. Used to scrub back through the tank's history.
    func asOf(_ t: Float) -> FamilyTree {
        var past: [Int: LifeRecord] = [:]
        for (id, r) in record where r.born <= t {
            var c = r
            if let d = r.died, d > t { c.died = nil; c.cause = nil }
            past[id] = c
        }
        return FamilyTree(record: past)
    }

    /// Who was swimming at time `t`: how many alive, and how many of them were hunters.
    func census(at t: Float) -> (alive: Int, hunters: Int) {
        var alive = 0, hunters = 0
        for r in record.values where r.born <= t && (r.died ?? .infinity) > t {
            alive += 1
            if r.genome.hunter > 0.5 { hunters += 1 }
        }
        return (alive, hunters)
    }

    func lineage(ofFounder id: Int) -> Lineage? { lineages.first { $0.founder == id } }

    /// The founder at the top of `id`'s line (itself if it has no recorded parent).
    func founder(of id: Int) -> Int? {
        guard var r = record[id] else { return nil }
        while let p = r.parent, let up = record[p] { r = up }
        return r.id
    }

    /// Just one line: its founder and everyone descended from it.
    func onlyLine(ofFounder f: Int) -> FamilyTree {
        FamilyTree(record: record.filter { founder(of: $0.key) == f })
    }

    /// One swimmer's close family: its children in birth order, and how many of everyone descended
    /// from it (children, grandchildren, ...) there have been and are still alive.
    struct Family: Equatable {
        var children: [Int] = []
        var livingChildren = 0
        var descendants = 0
        var livingDescendants = 0
    }

    func family(of id: Int) -> Family? {
        guard record[id] != nil else { return nil }
        var kids: [Int: [Int]] = [:]
        for r in record.values { if let p = r.parent { kids[p, default: []].append(r.id) } }
        var f = Family()
        f.children = (kids[id] ?? []).sorted { (record[$0]!.born, $0) < (record[$1]!.born, $1) }
        f.livingChildren = f.children.filter { record[$0]?.died == nil }.count
        var stack = f.children
        while let c = stack.popLast() {
            f.descendants += 1
            if record[c]?.died == nil { f.livingDescendants += 1 }
            stack.append(contentsOf: kids[c] ?? [])
        }
        return f
    }

    /// One hunt: who was eaten, by whom, and when.
    struct Hunt: Equatable {
        let prey: Int, hunter: Int, at: Float
    }

    /// How the founders who arrived after the start (strangers, visitors, guests) ended: starved,
    /// eaten, of old age, or still swimming. `medianLived` is the middle time, in seconds, that those
    /// who died had lived.
    struct ArrivalFates: Equatable {
        var starved = 0, eaten = 0, oldAge = 0, alive = 0
        /// How many of the arriving founders had at least one child.
        var bred = 0
        var medianLived: Float = 0
    }

    func arrivalFates() -> ArrivalFates {
        var f = ArrivalFates()
        var lived: [Float] = []
        let parents = Set(record.values.compactMap(\.parent))
        for r in record.values where r.parent == nil && r.born > 0 {
            if parents.contains(r.id) { f.bred += 1 }
            guard let d = r.died else { f.alive += 1; continue }
            lived.append(d - r.born)
            switch r.cause {
            case .starved: f.starved += 1
            case .eaten: f.eaten += 1
            case .oldAge: f.oldAge += 1
            case nil: break
            }
        }
        lived.sort()
        if !lived.isEmpty { f.medianLived = lived[lived.count / 2] }
        return f
    }

    /// How the children (not the founders) in lines that began at the start (`fromStart`) or later
    /// (`!fromStart`) ended: counts by cause, plus the middle life span in seconds of those who died.
    func childFates(fromStart: Bool) -> ArrivalFates {
        var f = ArrivalFates()
        var lived: [Float] = []
        func root(_ id: Int) -> LifeRecord? {
            var r = record[id]
            while let p = r?.parent, let up = record[p] { r = up }
            return r
        }
        for r in record.values where r.parent != nil {
            guard let top = root(r.id), (top.born == 0) == fromStart else { continue }
            guard let d = r.died else { f.alive += 1; continue }
            lived.append(d - r.born)
            switch r.cause {
            case .starved: f.starved += 1
            case .eaten: f.eaten += 1
            case .oldAge: f.oldAge += 1
            case nil: break
            }
        }
        lived.sort()
        if !lived.isEmpty { f.medianLived = lived[lived.count / 2] }
        return f
    }

    /// How deep lines went, in generations: a fairer yardstick than clock time when lives are minutes
    /// long. `median` and `deepest` are over lines that died out; `aliveDepth` is the depth of the
    /// deepest line still alive (0 if none).
    struct Depth: Equatable {
        var lines = 0, extinct = 0
        var median = 0, deepest = 0, aliveDepth = 0
        /// How many extinct lines got no further than their founder's children (generation 0 or 1).
        var shallow = 0
    }

    func depthSummary() -> Depth {
        var d = Depth()
        d.lines = lineages.count
        let gone = lineages.filter(\.isExtinct).map(\.deepestGeneration).sorted()
        d.extinct = gone.count
        if !gone.isEmpty { d.median = gone[gone.count / 2]; d.deepest = gone.last! }
        d.shallow = gone.filter { $0 <= 1 }.count
        d.aliveDepth = lineages.filter { !$0.isExtinct }.map(\.deepestGeneration).max() ?? 0
        return d
    }

    /// Average body and behaviour of one group of creatures.
    struct BodyAverage: Equatable {
        var creatures = 0
        var width: Float = 0, tail: Float = 0, beat: Float = 0, hunter: Float = 0
    }

    /// Are the long-lived lines built differently? Averages over every creature that ever lived in a
    /// line that reached `minDepth` generations (`lasting`) against everyone else (`brief`).
    func bodiesByLasting(minDepth: Int = 10) -> (lasting: BodyAverage, brief: BodyAverage) {
        var deep = Set<Int>()
        for l in lineages where l.deepestGeneration >= minDepth { deep.insert(l.founder) }
        func root(_ id: Int) -> Int {
            var r = record[id]!
            while let p = r.parent, let up = record[p] { r = up }
            return r.id
        }
        var sums = [BodyAverage(), BodyAverage()]
        for r in record.values {
            let k = deep.contains(root(r.id)) ? 0 : 1
            let h = r.genome.halfWidth
            sums[k].creatures += 1
            sums[k].width += h.reduce(0, +) / Float(max(h.count, 1))
            sums[k].tail += h.suffix(3).reduce(0, +) / 3
            sums[k].beat += r.genome.frequency
            sums[k].hunter += r.genome.hunter
        }
        func mean(_ a: BodyAverage) -> BodyAverage {
            guard a.creatures > 0 else { return a }
            let n = Float(a.creatures)
            return BodyAverage(creatures: a.creatures, width: a.width / n, tail: a.tail / n, beat: a.beat / n, hunter: a.hunter / n)
        }
        return (mean(sums[0]), mean(sums[1]))
    }

    /// Selection, measured directly: in each season, the mean body width of those who starved then,
    /// against the mean width of the parents of everyone born then (one entry per birth, so a parent
    /// that bred twice counts twice). If winter culls wide bodies, winter's parents are slimmer than
    /// winter's starved by more than in summer. `season` names the season at a time in seconds.
    struct Selection: Equatable {
        var season: String
        var starved = 0, births = 0
        var starvedWidth: Float = 0, parentWidth: Float = 0
        /// Parents' width minus the starved's width: negative means slimmer bodies bred while wider ones starved.
        var gap: Float { starved > 0 && births > 0 ? parentWidth - starvedWidth : 0 }
    }

    func selectionBySeason(_ season: (Float) -> String) -> [Selection] {
        func width(_ g: Genome) -> Float { g.halfWidth.reduce(0, +) / Float(max(g.halfWidth.count, 1)) }
        var by: [String: Selection] = [:]
        for r in record.values {
            if r.cause == .starved, let d = r.died {
                let k = season(d)
                by[k, default: Selection(season: k)].starved += 1
                by[k]!.starvedWidth += width(r.genome)
            }
            if let p = r.parent, let mum = record[p] {
                let k = season(r.born)
                by[k, default: Selection(season: k)].births += 1
                by[k]!.parentWidth += width(mum.genome)
            }
        }
        let order = ["spring", "summer", "autumn", "winter"]
        return by.values.map { s in
            var m = s
            if m.starved > 0 { m.starvedWidth /= Float(m.starved) }
            if m.births > 0 { m.parentWidth /= Float(m.births) }
            return m
        }.sorted { (order.firstIndex(of: $0.season) ?? 9, $0.season) < (order.firstIndex(of: $1.season) ?? 9, $1.season) }
    }

    /// The most recent hunts, newest first. Older saves that never noted the hunter are left out.
    func recentHunts(limit: Int = 12) -> [Hunt] {
        let all = record.values.compactMap { r -> Hunt? in
            guard r.cause == .eaten, let k = r.killer, let d = r.died else { return nil }
            return Hunt(prey: r.id, hunter: k, at: d)
        }
        return Array(all.sorted { $0.at != $1.at ? $0.at > $1.at : $0.prey > $1.prey }.prefix(limit))
    }

    /// Population and hunters alive at evenly spaced moments from 0 to `now`, worked out from
    /// when each creature was born and died. `steps` points, so a long life is still a short list.
    func history(now: Float, steps: Int = 60) -> [(time: Float, alive: Int, hunters: Int)] {
        guard steps > 1 else { return [] }
        return (0..<steps).map { k in
            let t = now * Float(k) / Float(steps - 1)
            var alive = 0, hunters = 0
            for r in record.values where r.born <= t && (r.died ?? .infinity) > t {
                alive += 1
                if r.genome.hunter > 0.5 { hunters += 1 }
            }
            return (t, alive, hunters)
        }
    }
}


/// Names given to lineages by hand, kept on the device (keyed by the founder's number, which never
/// changes). An empty name puts the generated one back.
enum LineageNames {
    static let key = "lineageNames"
    static var store: UserDefaults = .standard

    static func custom(forFounder id: Int) -> String? {
        (store.dictionary(forKey: key) as? [String: String])?[String(id)]
    }

    static func set(_ name: String, forFounder id: Int) {
        var d = (store.dictionary(forKey: key) as? [String: String]) ?? [:]
        let t = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        if t.isEmpty { d[String(id)] = nil } else { d[String(id)] = t }
        store.set(d, forKey: key)
    }
}

extension FamilyTree {
    /// Where a two-way scroll view should start so `point` (content coordinates) sits at (40%, 45%)
    /// of a `view`-sized window, as a unit anchor: anchored at u, the view shows offset u × (content − view).
    static func scrollAnchor(for point: CGPoint?, content: CGSize, view: CGSize) -> CGPoint {
        guard let p = point else { return .zero }
        func axis(_ p: CGFloat, _ c: CGFloat, _ v: CGFloat, _ at: CGFloat) -> CGFloat {
            c <= v ? 0 : min(1, max(0, (p - v * at) / (c - v)))
        }
        return CGPoint(x: axis(p.x, content.width, view.width, 0.4), y: axis(p.y, content.height, view.height, 0.45))
    }
}

// MARK: One swimmer's story

extension FamilyTree {
    /// One moment in a swimmer's life: how old it was, and what happened.
    struct StoryLine: Equatable {
        let age: Float
        let text: String
    }

    /// A swimmer's life as a short timeline, oldest first: born, each child, each swimmer it ate,
    /// its first algae meal, and how it ended (or that it's still alive at `now`). Only the first algae
    /// meal has a time in the record, so the rest are counted on the last line. Long lives keep the first and last few events.
    func story(of id: Int, now: Float, maxLines: Int = 8) -> [StoryLine]? {
        guard let r = record[id] else { return nil }
        func n(_ x: Int) -> String { x.formatted(.number.grouping(.automatic)) }
        func line(_ f: Int?) -> String { f.map { "the \(FamilyTree.displayName(forFounder: $0)) line" } ?? "an unknown line" }
        var born = r.parent.map { "Born to #\(n($0))" } ?? "Arrived as a founder"
        if r.parent == nil { born += " of \(line(id))" }
        var events: [StoryLine] = []
        for c in record.values where c.parent == id {
            events.append(StoryLine(age: c.born - r.born, text: "Had a child, #\(n(c.id))"))
        }
        if let m = r.firstMeal {
            events.append(StoryLine(age: m - r.born, text: "First meal: algae"))
        }
        var kills = 0
        for v in record.values where v.cause == .eaten && v.killer == id {
            kills += 1
            events.append(StoryLine(age: (v.died ?? v.born) - r.born, text: "Ate #\(n(v.id)) of \(line(founder(of: v.id)))"))
        }
        events.sort { $0.age != $1.age ? $0.age < $1.age : $0.text < $1.text }
        let room = max(2, maxLines - 2)
        if events.count > room {
            let head = room / 2, tail = room - head - 1
            let hidden = events.count - head - tail
            events = Array(events.prefix(head))
                + [StoryLine(age: events[head].age, text: "… \(hidden) more")]
                + Array(events.suffix(tail))
        }
        let pellets = max(0, r.eaten - kills)
        let algae = pellets == 0 ? "" : " · ate \(pellets) algae"
        let end: StoryLine
        if let died = r.died, let cause = r.cause {
            let how: String
            switch cause {
            case .starved: how = "Starved"
            case .oldAge: how = "Died of old age"
            case .eaten: how = "Eaten" + (r.killer.map { " by #\(n($0)) of \(line(founder(of: $0)))" } ?? "")
            }
            end = StoryLine(age: died - r.born, text: how + algae)
        } else {
            end = StoryLine(age: max(0, now - r.born), text: "Still swimming" + algae)
        }
        return [StoryLine(age: 0, text: born)] + events + [end]
    }

    /// An age as the story shows it: "0:45" under an hour, "2 h 05" after.
    static func storyAge(_ s: Float) -> String {
        let t = Int(max(0, s))
        return t >= 3600 ? String(format: "%d h %02d", t / 3600, t / 60 % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
}
