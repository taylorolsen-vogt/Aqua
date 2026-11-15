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
    let tree: FamilyTree
    let time: Float
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Int?

    private let colW: CGFloat = 26, rowH: CGFloat = 12, gap: CGFloat = 18, left: CGFloat = 16, top: CGFloat = 130

    private func color(_ founder: Int) -> Color {
        Color(hue: Double((founder &* 37) % 100) / 100, saturation: 0.6, brightness: 0.95)
    }

    var body: some View {
        let nodes = tree.nodes
        let index = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        var founderOf: [Int: Int] = [:]
        for n in nodes { founderOf[n.id] = n.parent.flatMap { founderOf[$0] } ?? n.id }
        let lineIdx = Dictionary(uniqueKeysWithValues: tree.lineages.enumerated().map { ($1.founder, $0) })
        let maxGen = nodes.map(\.generation).max() ?? 0
        let width = left * 2 + CGFloat(maxGen + 1) * colW + 110
        let height = top + CGFloat(nodes.count) * rowH + CGFloat(tree.lineages.count + 1) * gap + 40

        return ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            ScrollView([.horizontal, .vertical]) {
                Canvas { ctx, _ in
                    func pt(_ n: FamilyTree.Node) -> CGPoint {
                        CGPoint(x: left + CGFloat(n.generation) * colW, y: top + CGFloat(n.row) * rowH + CGFloat((lineIdx[founderOf[n.id] ?? n.id] ?? 0) + 1) * gap)
                    }
                    for line in tree.lineages {
                        guard let first = nodes.first(where: { $0.id == line.founder }) else { continue }
                        let c = color(line.founder)
                        let tag = "\(line.name) · \(line.living) alive / \(line.members)" + (line.isExtinct ? " · gone" : "")
                        ctx.draw(Text(tag).font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(c.opacity(line.isExtinct ? 0.45 : 0.95)),
                                 at: CGPoint(x: left, y: pt(first).y - 7), anchor: .bottomLeading)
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
                        if n.hunter {   // a red ring: this one hunted
                            ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)),
                                       with: .color(Color(red: 1, green: 0.2, blue: 0.2).opacity(n.alive ? 1 : 0.6)), lineWidth: 1.5)
                        }
                        if n.wasEaten {   // a small red x: this one was eaten
                            var x = Path()
                            x.move(to: CGPoint(x: p.x - 3.5, y: p.y - 3.5)); x.addLine(to: CGPoint(x: p.x + 3.5, y: p.y + 3.5))
                            x.move(to: CGPoint(x: p.x + 3.5, y: p.y - 3.5)); x.addLine(to: CGPoint(x: p.x - 3.5, y: p.y + 3.5))
                            ctx.stroke(x, with: .color(Color(red: 1, green: 0.25, blue: 0.2)), lineWidth: 1.6)
                        }
                        if n.id == picked {
                            ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)), with: .color(.white), lineWidth: 1.5)
                        }
                    }
                }
                .frame(width: width, height: height)
                .contentShape(Rectangle())
                .onTapGesture { loc in
                    func pt(_ n: FamilyTree.Node) -> CGPoint {
                        CGPoint(x: left + CGFloat(n.generation) * colW, y: top + CGFloat(n.row) * rowH + CGFloat((lineIdx[founderOf[n.id] ?? n.id] ?? 0) + 1) * gap)
                    }
                    let best = nodes.min { hypot(pt($0).x - loc.x, pt($0).y - loc.y) < hypot(pt($1).x - loc.x, pt($1).y - loc.y) }
                    if let b = best, hypot(pt(b).x - loc.x, pt(b).y - loc.y) < 16 { picked = b.id } else { picked = nil }
                }
            }
            .defaultScrollAnchor(.topLeading)
            VStack(alignment: .leading, spacing: 2) {
                Text("Family tree").font(.system(size: 15, weight: .semibold))
                Text(String(format: "%d creatures · %d lines · %d alive · %.0f min", nodes.count, tree.lineages.count, nodes.filter(\.alive).count, time / 60))
                    .font(.system(size: 11, design: .monospaced)).opacity(0.6)
                Text("red ring = hunter · red x = eaten").font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color(red: 1, green: 0.35, blue: 0.3)).opacity(0.85)
            }
            .foregroundStyle(.white).padding(.top, 54).padding(.leading, 18).allowsHitTesting(false)
            if let id = picked, let r = tree.record[id] {
                let end = r.died ?? time
                VStack(alignment: .leading, spacing: 2) {
                    Text("Creature #\(r.id) · generation \(r.generation)").font(.system(size: 13, weight: .semibold))
                    Text(String(format: "%@ · lived %.0f s · ate %d · %d children", r.died == nil ? "alive" : (r.cause == .starved ? "starved" : r.cause == .eaten ? "eaten" : "old age"), end - r.born, r.eaten, r.children))
                        .font(.system(size: 11, design: .monospaced)).opacity(0.7)
                    if r.genome.hunter >= Ecosystem.Settings().huntAt {
                        Text(String(format: "hunter (gene %.2f)", r.genome.hunter)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Color(red: 1, green: 0.4, blue: 0.35))
                    }
                    Text(r.parent.map { "child of #\($0)" } ?? "founder").font(.system(size: 11, design: .monospaced)).opacity(0.7)
                }
                .foregroundStyle(.white).padding(10).background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(18).allowsHitTesting(false)
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 26)).foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.top, 50).padding(.trailing, 18)
        }
        .preferredColorScheme(.dark)
    }
}
