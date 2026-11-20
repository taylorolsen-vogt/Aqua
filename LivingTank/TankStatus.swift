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
