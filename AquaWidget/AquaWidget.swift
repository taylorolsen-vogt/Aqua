import WidgetKit
import SwiftUI

private let fishFrameNames = ["Fish01", "Fish02", "Fish03", "Fish04", "Fish05"]

// MARK: - Timeline Provider

struct AquaProvider: TimelineProvider {
    func placeholder(in context: Context) -> AquaEntry {
        AquaEntry(date: Date(), frameIndex: 0)
    }

    func getSnapshot(in context: Context, completion: @escaping (AquaEntry) -> Void) {
        let current = Date()
        let frameIndex = frameIndex(for: current)
        let entry = AquaEntry(date: current, frameIndex: frameIndex)
        completion(entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AquaEntry>) -> Void) {
        let currentDate = Date()
        var entries: [AquaEntry] = []

        for step in 0..<fishFrameNames.count {
            guard let date = Calendar.current.date(byAdding: .second, value: step * 3, to: currentDate) else { continue }
            entries.append(
                AquaEntry(
                    date: date,
                    frameIndex: step
                )
            )
        }

        let refreshDate = Calendar.current.date(byAdding: .second, value: fishFrameNames.count * 3, to: currentDate) ?? currentDate
        let timeline = Timeline(entries: entries, policy: .after(refreshDate))
        completion(timeline)
    }

    private func frameIndex(for date: Date) -> Int {
        let seconds = Int(date.timeIntervalSince1970)
        return (seconds / 3) % fishFrameNames.count
    }
}

// MARK: - Timeline Entry

struct AquaEntry: TimelineEntry {
    let date: Date
    let frameIndex: Int
}

// MARK: - Widget View

struct AquaWidgetEntryView: View {
    var entry: AquaProvider.Entry

    var body: some View {
        bowlWidget
    }

    private var bowlWidget: some View {
        ZStack {
            Image("bowl")
                .resizable()
                .scaledToFit()

            Image(fishFrameNames[min(entry.frameIndex, fishFrameNames.count - 1)])
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 46)
                .offset(y: 6)
        }
        .padding(12)
        .containerBackground(for: .widget) { Color.clear }
    }

}

// MARK: - Widget Configuration

struct AquaWidget: Widget {
    let kind: String = "AquaWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AquaProvider()) { entry in
            AquaWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Aqua")
        .description("Your aquarium, always with you.")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}

// MARK: - Previews

#Preview(as: .systemSmall) {
    AquaWidget()
} timeline: {
    AquaEntry(date: .now, frameIndex: 0)
    AquaEntry(date: Date(timeIntervalSinceNow: 3), frameIndex: 1)
    AquaEntry(date: Date(timeIntervalSinceNow: 6), frameIndex: 2)
    AquaEntry(date: Date(timeIntervalSinceNow: 9), frameIndex: 3)
    AquaEntry(date: Date(timeIntervalSinceNow: 12), frameIndex: 4)
}


