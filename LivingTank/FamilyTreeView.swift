import SwiftUI

/// Lets the screen reach the running tank to read its family record.
final class TankHandle {
    weak var tank: Tank?
    func snapshot() -> (record: [Int: LifeRecord], time: Float)? {
        guard let eco = tank?.ecosystem else { return nil }
        return (eco.record, eco.time)
    }
}

/// The record on screen: every creature that ever lived, one dot each, columns = generation,
/// each named lineage a block of rows; lines run from parent to child. Scrolls both ways.
struct FamilyTreeView: View {
    let tree: FamilyTree
    let time: Float
    @Environment(\.dismiss) private var dismiss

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
                    for n in nodes {
                        let c = color(founderOf[n.id] ?? n.id).opacity(n.alive ? 1 : 0.35)
                        let p = pt(n)
                        if let pid = n.parent, let par = index[pid] {
                            let q = pt(par)
                            var path = Path()
                            path.move(to: q)
                            path.addLine(to: CGPoint(x: q.x, y: p.y))
                            path.addLine(to: p)
                            ctx.stroke(path, with: .color(c.opacity(0.5)), lineWidth: 1)
                        }
                        let r: CGFloat = n.alive ? 3.5 : 2.2
                        ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(c))
                    }
                }
                .frame(width: width, height: height)
            }
            .defaultScrollAnchor(.topLeading)
            VStack(alignment: .leading, spacing: 2) {
                Text("Family tree").font(.system(size: 15, weight: .semibold))
                Text(String(format: "%d creatures · %d lines · %d alive · %.0f min", nodes.count, tree.lineages.count, nodes.filter(\.alive).count, time / 60))
                    .font(.system(size: 11, design: .monospaced)).opacity(0.6)
            }
            .foregroundStyle(.white).padding(.top, 54).padding(.leading, 18).allowsHitTesting(false)
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 26)).foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.top, 50).padding(.trailing, 18)
        }
        .preferredColorScheme(.dark)
    }
}
