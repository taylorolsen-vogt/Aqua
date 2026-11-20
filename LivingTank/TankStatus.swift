import Foundation

/// A tiny note about the tank that the home-screen widget can read. The app writes it whenever
/// it saves the tank; it lives in a folder shared between the app and the widget (an app group).
struct TankStatus: Codable, Equatable {
    var alive: Int
    var generation: Int
    var born: Int
    var savedAt: Double
    var hunters: Int? = nil
    /// Season of the tank's slow year (empty or nil when seasons are off).
    var season: String? = nil
    /// The latest thing worth noticing ("A hunter appeared", "Down to 3 swimmers"), kept until something newer happens.
    var event: String? = nil

    /// Works out the latest event by comparing this save with the one before it (nil = nothing new, keep the old one).
    static func newEvent(previous: TankStatus?, alive: Int, hunters: Int, generation: Int) -> String? {
        guard let p = previous else { return nil }
        if alive <= 3 && (p.alive > 3) { return "Down to \(alive) swimmer\(alive == 1 ? "" : "s")" }
        if hunters > 0 && (p.hunters ?? 0) == 0 { return "A hunter appeared" }
        if hunters == 0 && (p.hunters ?? 0) > 0 { return "The hunters are gone" }
        if generation >= p.generation + 5 { return "Generation \(generation) reached" }
        return nil
    }

    static let group = "group.com.taylorolsenvogt.aquaapp"
    static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appending(path: "status.json")
    }
    func write() {
        guard let url = Self.url, let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }
    static func read() -> TankStatus? {
        guard let url = url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(TankStatus.self, from: data)
    }

    /// Pictures of the live tank for the widget, cropped to its shapes. Written by the app.
    static func pictureURL(_ name: String) -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appending(path: "tank-\(name).png")
    }
}
