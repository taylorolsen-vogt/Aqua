import WidgetKit
import SwiftUI

struct TankEntry: TimelineEntry {
    let date: Date
    let status: TankStatus?
    let small: UIImage?
    let medium: UIImage?
}

func tankEntry(_ status: TankStatus?) -> TankEntry {
    func picture(_ name: String) -> UIImage? {
        guard let url = TankStatus.pictureURL(name), let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }
    return TankEntry(date: .now, status: status, small: picture("small"), medium: picture("medium"))
}

struct TankProvider: TimelineProvider {
    func placeholder(in context: Context) -> TankEntry {
        tankEntry(TankStatus(alive: 8, generation: 12, born: 40, savedAt: Date().timeIntervalSince1970, hunters: 3))
    }
    func getSnapshot(in context: Context, completion: @escaping (TankEntry) -> Void) {
        completion(tankEntry(TankStatus.read()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<TankEntry>) -> Void) {
        completion(Timeline(entries: [tankEntry(TankStatus.read())], policy: .after(.now.addingTimeInterval(15 * 60))))
    }
}

struct TankWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: TankEntry

    private var picture: UIImage? { family == .systemSmall ? entry.small : entry.medium }

    var body: some View {
        // The text keeps the system's margins; the picture is the widget's background, so it runs edge to edge
        // (inside the content it sat in a dark frame of padding).
        label
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .containerBackground(for: .widget) { backdrop }
    }

    @ViewBuilder private var backdrop: some View {
        ZStack {
            if let picture {
                Image(uiImage: picture).resizable().scaledToFill()
            } else {
                // No picture of the tank yet: deep water, a soft light from above.
                LinearGradient(colors: [Color(red: 0.05, green: 0.42, blue: 0.55), Color(red: 0.02, green: 0.16, blue: 0.32),
                                        Color(red: 0.01, green: 0.04, blue: 0.14)], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Color(red: 0.6, green: 0.9, blue: 1).opacity(0.35), .clear],
                               center: UnitPoint(x: 0.7, y: -0.05), startRadius: 0, endRadius: 200)
            }
            // A light shade under the words only, so the water stays bright.
            LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: UnitPoint(x: 0.5, y: 0.6), endPoint: .bottom)
        }
    }

    @ViewBuilder private var label: some View {
        if let s = entry.status {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(s.alive) alive")
                    .font(.system(size: family == .systemSmall ? 17 : 19, weight: .semibold, design: .rounded))
                Text(detail(s)).font(.system(size: 11, weight: .regular, design: .rounded)).opacity(0.8)
            }
            .foregroundStyle(.white).shadow(color: .black.opacity(0.4), radius: 2)
        } else {
            Text("Open Aqua to start the tank").font(.system(size: 12, design: .rounded)).foregroundStyle(.white.opacity(0.85))
        }
    }

    private func detail(_ s: TankStatus) -> String {
        var t = "generation \(s.generation)"
        if let h = s.hunters, h > 0, family != .systemSmall || h > 0 { t += " · \(h) hunter\(h == 1 ? "" : "s")" }
        return t
    }
}

@main
struct AquaTankWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AquaTank", provider: TankProvider()) { TankWidgetView(entry: $0) }
            .configurationDisplayName("Aqua")
            .description("A picture of your tank, with who is alive and which generation.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
