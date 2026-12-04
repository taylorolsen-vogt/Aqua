import SwiftUI

/// Lets the screen reach the running tank to read its family record.
final class TankHandle {
    weak var tank: Tank?
    func snapshot() -> (record: [Int: LifeRecord], time: Float)? {
        // While a saved tank catches up, its family record as saved.
        guard let eco = tank?.ecosystem else { return tank?.restoring }
        return (eco.record, eco.time)
    }
}

/// The record on screen: every creature that ever lived, one dot each, columns = generation,
/// each named lineage a block of rows; lines run from parent to child. Scrolls both ways.
struct FamilyTreeView: View {
    @State private var fullTree: FamilyTree
    let time: Float
    /// Where each line has spent its time, for the "keeps to" line on the card.
    let lineMap: LineMap
    /// `focus`: open with this creature picked and scrolled into view (the swimmer being followed).
    init(tree: FamilyTree, time: Float, focus: Int? = nil, lineMap: LineMap = LineMap()) {
        _fullTree = State(initialValue: tree); self.time = time; self.lineMap = lineMap
        if let f = focus, tree.record[f] != nil {
            _picked = State(initialValue: f)
            // A big tree is too tall to draw to its newest swimmers, so start on this one's line.
            _onlyLine = State(initialValue: tree.founder(of: f))
        }
        // `-scrubHalf`: open already scrubbed to half the tank's age, to look at it without dragging.
        if ProcessInfo.processInfo.arguments.contains("-scrubHalf") { _scrub = State(initialValue: time / 2) }
        // `-huntsList`: open the recent-hunts list straight away.
        if ProcessInfo.processInfo.arguments.contains("-huntsList") { _showHunts = State(initialValue: true) }
    }
    /// nil = now; otherwise the moment (seconds) the tree is being scrubbed back to.
    @State private var scrub: Float?
    /// When set, only this founder's line is shown.
    @State private var onlyLine: Int?
    private var tree: FamilyTree {
        let t = scrub.map { fullTree.asOf($0) } ?? fullTree
        return onlyLine.map { t.onlyLine(ofFounder: $0) } ?? t
    }
    @Environment(\.dismiss) private var dismiss
    @State private var renaming = false
    @State private var newName = ""
    @State private var picked: Int?
    @State private var zoom: CGFloat = 1
    @State private var pinchBase: CGFloat = 1
    @State private var showHunts = false

    private let colW: CGFloat = 26, rowH: CGFloat = 12, gap: CGFloat = 18, left: CGFloat = 16, top: CGFloat = 130

    private func color(_ founder: Int) -> Color { TreeCanvas.color(founder) }

    /// The whole tree as a picture (black background, caption on top) for the share sheet.
    @MainActor private func sharePicture(width: CGFloat, height: CGFloat) -> Image? {
        let zoom = min(1, 3000 / max(width, height))
        let alive = tree.nodes.filter(\.alive).count
        let view = ZStack(alignment: .topLeading) {
            Color.black
            TreeCanvas(tree: tree, zoom: zoom, picked: nil)
            VStack(alignment: .leading, spacing: 2) {
                Text("Aqua family tree").font(.system(size: 16, weight: .semibold))
                Text(String(format: "%d creatures · %d lines · %d alive · %.0f min", tree.nodes.count, tree.lineages.count, alive, time / 60))
                    .font(.system(size: 11, design: .monospaced)).opacity(0.6)
            }.foregroundStyle(.white).padding(.top, 40).padding(.leading, 18)
        }
        .frame(width: width * zoom, height: height * zoom)
        let r = ImageRenderer(content: view)
        r.scale = 2
        guard let ui = r.uiImage else { return nil }
        return Image(uiImage: ui)
    }

    var body: some View {
        let nodes = tree.nodes
        let index = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        var founderOf: [Int: Int] = [:]
        for n in nodes { founderOf[n.id] = n.parent.flatMap { founderOf[$0] } ?? n.id }
        let lineIdx = Dictionary(uniqueKeysWithValues: tree.lineages.enumerated().map { ($1.founder, $0) })
        let founders = founderOf
        let maxGen = nodes.map(\.generation).max() ?? 0
        let width = left * 2 + CGFloat(maxGen + 1) * colW + 110
        let height = top + CGFloat(nodes.count) * rowH + CGFloat(tree.lineages.count + 1) * gap + 40

        let z = zoom
        func pt(_ n: FamilyTree.Node) -> CGPoint {
            CGPoint(x: (left + CGFloat(n.generation) * colW) * z, y: (top + CGFloat(n.row) * rowH + CGFloat((lineIdx[founderOf[n.id] ?? n.id] ?? 0) + 1) * gap) * z)
        }

        return ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            GeometryReader { geo in
            ScrollView([.horizontal, .vertical]) {
                TreeCanvas(tree: tree, zoom: z, picked: picked)
                .frame(width: width * z, height: height * z)
                .contentShape(Rectangle())
                .onTapGesture { loc in
                    let best = nodes.min { hypot(pt($0).x - loc.x, pt($0).y - loc.y) < hypot(pt($1).x - loc.x, pt($1).y - loc.y) }
                    if let b = best, hypot(pt(b).x - loc.x, pt(b).y - loc.y) < 16 { picked = b.id } else { picked = nil }
                }
                // Room under the last row, so the newest swimmers can scroll clear of the card and slider.
                .padding(.bottom, 340)
            }
            // Open with the picked creature at about (40%, 45%) of the screen. `scrollTo` on a marker
            // didn't land in this two-way scroll view, so the starting anchor is worked out instead.
            .defaultScrollAnchor({
                let a = FamilyTree.scrollAnchor(for: picked.flatMap { index[$0] }.map(pt),
                                                content: CGSize(width: width * z, height: height * z + 340), view: geo.size)
                return UnitPoint(x: a.x, y: a.y)
            }())
            }
            .padding(.top, 50)
            .simultaneousGesture(MagnifyGesture().onChanged { v in
                zoom = min(3, max(0.12, pinchBase * v.magnification))
            }.onEnded { _ in pinchBase = zoom })
            Canvas { ctx, size in
                let h = fullTree.history(now: max(time, 1))
                let peak = CGFloat(max(h.map(\.alive).max() ?? 1, 1))
                let w = size.width, ht = size.height
                func line(_ f: (Int, Int, Int) -> Int, _ c: Color) {
                    var path = Path()
                    for (k, p) in h.enumerated() {
                        let pt = CGPoint(x: w * CGFloat(k) / CGFloat(max(h.count - 1, 1)), y: ht - ht * CGFloat(f(p.alive, p.hunters, 0)) / peak)
                        k == 0 ? path.move(to: pt) : path.addLine(to: pt)
                    }
                    ctx.stroke(path, with: .color(c), lineWidth: 1.5)
                }
                line({ a, _, _ in a }, .white.opacity(0.8))
                line({ _, hu, _ in hu }, .red)
                if let sc = scrub {
                    let x = w * CGFloat(sc / max(time, 1))
                    ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: ht)) }, with: .color(.white.opacity(0.9)), lineWidth: 1)
                }
            }
            .frame(height: 40).padding(.top, 112).padding(.horizontal, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 2) {
                Text(onlyLine.map { "Family tree · the \(FamilyTree.displayName(forFounder: $0)) line" } ?? "Family tree").font(.system(size: 15, weight: .semibold))
                Text(String(format: "%d creatures · %d lines · %d alive · %.0f min", nodes.count, tree.lineages.count, nodes.filter(\.alive).count, (scrub ?? time) / 60) + (scrub == nil ? "" : " · then"))
                    .font(.system(size: 11, design: .monospaced)).opacity(0.6)
                if let sc = scrub {
                    let c = fullTree.census(at: sc)
                    Text("then: \(c.alive) swimming, \(c.hunters) of them hunters").font(.system(size: 11, design: .monospaced)).opacity(0.8)
                }
                let hh = fullTree.history(now: max(time, 1))
                let peakAlive = hh.map(\.alive).max() ?? 0
                let nowH = hh.last?.hunters ?? 0, nowA = hh.last?.alive ?? 0
                Text(String(format: "white: alive (peak %d) · red: hunters (now %d of %d) · 0 to %.0f min", peakAlive, nowH, nowA, time / 60))
                    .font(.system(size: 9, design: .monospaced)).opacity(0.5)
            }
            .foregroundStyle(.white).padding(.top, 54).padding(.leading, 18).allowsHitTesting(false)
            if let id = picked, let r = tree.record[id] {
                let end = r.died ?? time
                VStack(alignment: .leading, spacing: 8) {
                Button("Rename line") {
                    newName = FamilyTree.displayName(forFounder: founders[id] ?? id)
                    renaming = true
                }
                .font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(.white.opacity(0.8))
                .padding(.leading, 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Creature #\(r.id) · generation \(r.generation)").font(.system(size: 13, weight: .semibold))
                    Text(String(format: "%@ · lived %.0f s · ate %d · %d children", r.died == nil ? "alive" : (r.cause == .starved ? "starved" : r.cause == .eaten ? "eaten" : "old age"), end - r.born, r.eaten, r.children))
                        .font(.system(size: 11, design: .monospaced)).opacity(0.7)
                    if r.cause == .eaten, let k = r.killer {
                        Text("eaten by #\(k) of \(FamilyTree.displayName(forFounder: founders[k] ?? k))")
                            .font(.system(size: 11, design: .monospaced)).foregroundStyle(.red.opacity(0.9))
                    }
                    Text(r.parent.map { "child of #\($0)" } ?? "founder").font(.system(size: 11, design: .monospaced)).opacity(0.7)
                    if let place = lineMap.describe(founder: founders[id] ?? id) {
                        HStack(alignment: .center, spacing: 8) {
                            if let shares = lineMap.shares(founder: founders[id] ?? id) { LineMapGrid(shares: shares) }
                            Text("\(FamilyTree.displayName(forFounder: founders[id] ?? id)) line keeps to: \(place)")
                                .font(.system(size: 11, design: .monospaced)).opacity(0.7)
                        }
                    }
                    if let fam = tree.family(of: id), !fam.children.isEmpty {
                        let shown = fam.children.prefix(6).map { "#\($0.formatted(.number.grouping(.automatic)))\(tree.record[$0]?.died == nil ? "" : "†")" }.joined(separator: " ")
                        Text("children: \(shown)\(fam.children.count > 6 ? " …" : "") · \(fam.livingChildren) alive")
                            .font(.system(size: 11, design: .monospaced)).opacity(0.7)
                        if fam.descendants > fam.children.count {
                            Text("\(fam.descendants) descendants · \(fam.livingDescendants) alive")
                                .font(.system(size: 11, design: .monospaced)).opacity(0.7)
                        }
                    }
                    if let story = tree.story(of: id, now: time, maxLines: 7) {
                        Divider().overlay(.white.opacity(0.2)).padding(.vertical, 2)
                        ForEach(Array(story.enumerated()), id: \.offset) { _, s in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(FamilyTree.storyAge(s.age)).frame(width: 52, alignment: .trailing).opacity(0.5)
                                Text(s.text)
                            }
                            .font(.system(size: 11, design: .monospaced)).opacity(0.85)
                        }
                    }
                }
                .foregroundStyle(.white).padding(10).background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.15)))
                .allowsHitTesting(false)
                }
                // Above the time slider and the buttons, so nothing overlaps.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.leading, 18).padding(.bottom, 110)
            }
            VStack(spacing: 2) {
                Slider(value: Binding(get: { scrub ?? time }, set: { scrub = $0 >= time - 0.5 ? nil : $0 }), in: 0...max(time, 1))
                Text(scrub == nil ? "now · drag to look back" : String(format: "%.0f min ago · drag right for now", (time - (scrub ?? time)) / 60))
                    .font(.system(size: 9, design: .monospaced)).opacity(0.6)
            }
            .foregroundStyle(.white).padding(.horizontal, 18).padding(.bottom, 56)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            HStack(spacing: 8) {
                Button("Fit") { let b = UIScreen.main.bounds; zoom = max(0.12, min(1, b.width / width, (b.height - 150) / height)); pinchBase = zoom }
                Button("100%") { zoom = 1; pinchBase = 1 }
                Button("Hunts") { showHunts = true }
                if onlyLine != nil { Button("All lines") { onlyLine = nil } }
                if let img = sharePicture(width: width, height: height) {
                    ShareLink(item: img, preview: SharePreview("Aqua family tree", image: img)) { Image(systemName: "square.and.arrow.up") }
                }
            }
            .font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(.white.opacity(0.8))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(18)
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 26)).foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.top, 50).padding(.trailing, 18)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showHunts) {
            let hunts = tree.recentHunts()
            VStack(alignment: .leading, spacing: 8) {
                Text("Recent hunts").font(.system(size: 15, weight: .semibold))
                if hunts.isEmpty {
                    Text("Nobody has been eaten yet.").font(.system(size: 12, design: .monospaced)).opacity(0.6)
                }
                ForEach(hunts, id: \.prey) { h in
                    Button { picked = h.prey; showHunts = false } label: {
                        Text(String(format: "%.0f min · #%d of %@ ate #%d of %@", h.at / 60, h.hunter,
                                    FamilyTree.displayName(forFounder: founders[h.hunter] ?? h.hunter), h.prey,
                                    FamilyTree.displayName(forFounder: founders[h.prey] ?? h.prey)))
                            .font(.system(size: 11, design: .monospaced)).multilineTextAlignment(.leading)
                    }
                }
                Spacer()
            }
            .foregroundStyle(.white).padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black).presentationDetents([.medium]).preferredColorScheme(.dark)
        }
        .alert("Name this line", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") {
                if let id = picked { LineageNames.set(newName, forFounder: founders[id] ?? id) }
                fullTree = FamilyTree(record: fullTree.record)
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Leave it empty to go back to the original name.") }
    }
}

/// The tree itself, drawn at a zoom; used on screen and to make the shared picture.
struct TreeCanvas: View {
    let tree: FamilyTree
    let zoom: CGFloat
    var picked: Int?
    static let colW: CGFloat = 26, rowH: CGFloat = 12, gap: CGFloat = 18, left: CGFloat = 16, top: CGFloat = 130

    static func color(_ founder: Int) -> Color {
        Color(hue: Double((founder &* 37) % 100) / 100, saturation: 0.6, brightness: 0.95)
    }

    /// The scroll anchor that puts `point` (in content coordinates) at (40%, 45%) of a `view`-sized
    /// window: a scroll view anchored at `u` shows the content offset u × (content − view).
    static func anchor(for point: CGPoint?, content: CGSize, view: CGSize) -> UnitPoint {
        guard let p = point else { return .topLeading }
        func axis(_ p: CGFloat, _ c: CGFloat, _ v: CGFloat, _ at: CGFloat) -> CGFloat {
            c <= v ? 0 : min(1, max(0, (p - v * at) / (c - v)))
        }
        return UnitPoint(x: axis(p.x, content.width, view.width, 0.4), y: axis(p.y, content.height, view.height, 0.45))
    }

    var body: some View {
        let nodes = tree.nodes
        let index = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        var founderOf: [Int: Int] = [:]
        for n in nodes { founderOf[n.id] = n.parent.flatMap { founderOf[$0] } ?? n.id }
        let lineIdx = Dictionary(uniqueKeysWithValues: tree.lineages.enumerated().map { ($1.founder, $0) })
        let z = zoom, left = Self.left, colW = Self.colW, rowH = Self.rowH, gap = Self.gap, top = Self.top
        func pt(_ n: FamilyTree.Node) -> CGPoint {
            CGPoint(x: (left + CGFloat(n.generation) * colW) * z, y: (top + CGFloat(n.row) * rowH + CGFloat((lineIdx[founderOf[n.id] ?? n.id] ?? 0) + 1) * gap) * z)
        }
        func color(_ f: Int) -> Color { Self.color(f) }
        return Canvas { ctx, _ in
            for line in tree.lineages {
                guard let first = nodes.first(where: { $0.id == line.founder }) else { continue }
                let c = color(line.founder)
                let tag = "\(line.name) · \(line.living) alive / \(line.members)" + (line.isExtinct ? " · gone" : "")
                ctx.draw(Text(tag).font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(c.opacity(line.isExtinct ? 0.45 : 0.95)),
                         at: CGPoint(x: left * z, y: pt(first).y - 7), anchor: .bottomLeading)
            }
            // The tapped creature's ancestors, so its line back to the founder stands out.
            var chain = Set<Int>()
            var walk = picked
            while let w = walk { chain.insert(w); walk = index[w]?.parent }
            for n in nodes {
                let c = color(founderOf[n.id] ?? n.id).opacity(n.alive ? 1 : 0.35)
                let p = pt(n)
                if let pid = n.parent, let par = index[pid] {
                    let q = pt(par)
                    var path = Path()
                    path.move(to: q)
                    path.addLine(to: CGPoint(x: q.x, y: p.y))
                    path.addLine(to: p)
                    ctx.stroke(path, with: .color(c.opacity(chain.contains(n.id) ? 1 : 0.5)), lineWidth: chain.contains(n.id) ? 2.5 : 1)
                }
                let r: CGFloat = n.alive ? 3.5 : 2.2
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(c))
                if n.id == picked {
                    ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)), with: .color(.white), lineWidth: 1.5)
                }
            }
        }
    }
}

/// A tiny picture of the tank, surface at the top, each cell as bright as the share of time
/// the line spends there. The heater's cell on the floor has an orange edge.
struct LineMapGrid: View {
    let shares: [Float]

    var body: some View {
        let top = max(shares.max() ?? 0, 1e-6)
        let heater = (LineMap.rows - 1) * LineMap.columns + LineMap.columns / 3
        VStack(spacing: 1) {
            ForEach(0..<LineMap.rows, id: \.self) { r in
                HStack(spacing: 1) {
                    ForEach(0..<LineMap.columns, id: \.self) { c in
                        let i = r * LineMap.columns + c
                        Rectangle()
                            .fill(Color.cyan.opacity(0.08 + 0.92 * Double(shares[i] / top)))
                            .frame(width: 8, height: 8)
                            .overlay(i == heater ? Rectangle().stroke(Color.orange.opacity(0.8), lineWidth: 1) : nil)
                    }
                }
            }
        }
        .padding(2)
        .overlay(RoundedRectangle(cornerRadius: 2).stroke(.white.opacity(0.3), lineWidth: 0.5))
        .accessibilityLabel("map of where this line swims")
    }
}
