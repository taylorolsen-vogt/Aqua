import WidgetKit
import SwiftUI

struct TankEntry: TimelineEntry {
    let date: Date
    let status: TankStatus?
}

struct TankProvider: TimelineProvider {
    func placeholder(in context: Context) -> TankEntry {
        TankEntry(date: .now, status: TankStatus(alive: 8, generation: 12, born: 40, savedAt: Date().timeIntervalSince1970))
    }
    func getSnapshot(in context: Context, completion: @escaping (TankEntry) -> Void) {
        completion(TankEntry(date: .now, status: TankStatus.read()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<TankEntry>) -> Void) {
        let entry = TankEntry(date: .now, status: TankStatus.read())
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(15 * 60))))
    }
}

/// A small drawn fish (body, tail, eye), pointing right, in a box of the given width.
struct WidgetFish: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let w = r.width, h = r.height
        p.move(to: CGPoint(x: r.minX + w, y: r.minY + h * 0.5))
        p.addQuadCurve(to: CGPoint(x: r.minX + w * 0.30, y: r.minY),
                       control: CGPoint(x: r.minX + w * 0.80, y: r.minY - h * 0.1))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + h * 0.12))
        p.addQuadCurve(to: CGPoint(x: r.minX + w * 0.12, y: r.minY + h * 0.5),
                       control: CGPoint(x: r.minX + w * 0.08, y: r.minY + h * 0.3))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY + h * 0.88),
                       control: CGPoint(x: r.minX + w * 0.08, y: r.minY + h * 0.7))
        p.addLine(to: CGPoint(x: r.minX + w * 0.30, y: r.minY + h))
        p.addQuadCurve(to: CGPoint(x: r.minX + w, y: r.minY + h * 0.5),
                       control: CGPoint(x: r.minX + w * 0.80, y: r.minY + h * 1.1))
        return p
    }
}

/// The tank as a little picture: light from above, bubbles, and one fish per creature alive.
struct TankScene: View {
    var status: TankStatus?
    private func unit(_ i: Int, _ k: Int) -> Double {
        let x = sin(Double(i * 127 + k * 311 + (status?.generation ?? 0) * 17)) * 43758.5453
        return x - x.rounded(.down)
    }
    var body: some View {
        Canvas { ctx, size in
            // light rays from the surface
            for i in 0..<4 {
                let x = size.width * (0.15 + 0.25 * Double(i)) + unit(i, 1) * 10
                var ray = Path()
                ray.move(to: CGPoint(x: x - 6, y: 0)); ray.addLine(to: CGPoint(x: x + 6, y: 0))
                ray.addLine(to: CGPoint(x: x + 34, y: size.height)); ray.addLine(to: CGPoint(x: x - 20, y: size.height))
                ctx.fill(ray, with: .linearGradient(
                    Gradient(colors: [.white.opacity(0.13), .white.opacity(0)]),
                    startPoint: CGPoint(x: x, y: 0), endPoint: CGPoint(x: x, y: size.height * 0.8)))
            }
            // bubbles
            for i in 0..<9 {
                let d = 2 + unit(i, 2) * 3
                let r = CGRect(x: unit(i, 3) * size.width, y: unit(i, 4) * size.height, width: d, height: d)
                ctx.stroke(Path(ellipseIn: r), with: .color(.white.opacity(0.35)), lineWidth: 0.7)
            }
            // fish
            let n = min(status?.alive ?? 0, 14)
            for i in 0..<n {
                let w = 14 + unit(i, 5) * 10
                let h = w * 0.45
                let x = 6 + unit(i, 6) * (size.width - w - 12)
                let y = size.height * (0.12 + 0.76 * unit(i, 7))
                let hue = 0.45 + unit(i, 8) * 0.25
                var c = ctx
                let flip = unit(i, 9) < 0.5
                c.translateBy(x: x + w / 2, y: y + h / 2)
                if flip { c.scaleBy(x: -1, y: 1) }
                c.translateBy(x: -w / 2, y: -h / 2)
                let box = CGRect(x: 0, y: 0, width: w, height: h)
                c.fill(WidgetFish().path(in: box),
                       with: .color(Color(hue: hue, saturation: 0.55, brightness: 0.95).opacity(0.9)))
                c.fill(Path(ellipseIn: CGRect(x: w * 0.74, y: h * 0.32, width: 1.8, height: 1.8)),
                       with: .color(.black.opacity(0.7)))
            }
        }
    }
}

struct TankWidgetView: View {
    var entry: TankEntry
    var body: some View {
        ZStack(alignment: .topLeading) {
            TankScene(status: entry.status)
            VStack(alignment: .leading, spacing: 2) {
                Text("AQUA").font(.caption2.weight(.semibold)).tracking(2).opacity(0.75)
                if let s = entry.status {
                    Text("\(s.alive)").font(.system(size: 40, weight: .light, design: .rounded))
                    Text(s.alive == 1 ? "creature alive" : "creatures alive").font(.footnote)
                    Spacer(minLength: 0)
                    Text("generation \(s.generation)").font(.caption2).opacity(0.85)
                    Text("seen \(Date(timeIntervalSince1970: s.savedAt), style: .relative) ago")
                        .font(.caption2).opacity(0.6)
                } else {
                    Spacer()
                    Text("Open Aqua to start the tank.").font(.footnote)
                }
            }
            .shadow(color: .black.opacity(0.35), radius: 3)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(LinearGradient(colors: [Color(red: 0.10, green: 0.42, blue: 0.55),
                                                     Color(red: 0.02, green: 0.16, blue: 0.30),
                                                     Color(red: 0.0, green: 0.05, blue: 0.12)],
                                            startPoint: .top, endPoint: .bottom), for: .widget)
    }
}

@main
struct AquaTankWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AquaTank", provider: TankProvider()) { TankWidgetView(entry: $0) }
            .configurationDisplayName("Aqua")
            .description("How the tank is doing: who is alive and which generation.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
