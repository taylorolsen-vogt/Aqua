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

struct TankWidgetView: View {
    var entry: TankEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("AQUA").font(.caption2.weight(.semibold)).tracking(2).opacity(0.7)
            if let s = entry.status {
                Text("\(s.alive)").font(.system(size: 44, weight: .light, design: .rounded))
                Text(s.alive == 1 ? "creature alive" : "creatures alive").font(.footnote)
                Text("generation \(s.generation)").font(.caption).opacity(0.8)
                Text("seen \(Date(timeIntervalSince1970: s.savedAt), style: .relative) ago")
                    .font(.caption2).opacity(0.6)
            } else {
                Spacer()
                Text("Open Aqua to start the tank.").font(.footnote)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(LinearGradient(colors: [Color(red: 0.02, green: 0.18, blue: 0.30),
                                                     Color(red: 0.0, green: 0.07, blue: 0.14)],
                                            startPoint: .top, endPoint: .bottom), for: .widget)
    }
}

@main
struct AquaTankWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AquaTank", provider: TankProvider()) { TankWidgetView(entry: $0) }
            .configurationDisplayName("Aqua")
            .description("How the tank is doing: who is alive and which generation.")
            .supportedFamilies([.systemSmall])
    }
}
