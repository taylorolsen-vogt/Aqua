import Foundation

/// A tank's starting swimmers, small enough to send in a message: the genomes of whoever is alive
/// now (or the whole family if none are). Someone else can begin a new tank from the same swimmers.
struct TankSeed: Codable, Equatable {
    /// Version 2 since the swimmers can feel each other (110 brain weights). The app before that
    /// read any `aqua-tank:1:` code and crashed on the bigger brains, so new codes carry a new
    /// version it turns away ("Couldn't use that code") instead.
    static let prefix = "aqua-tank:2:"
    /// Codes made before then (98 brain weights). Still read: their brains are upgraded on the way in.
    static let oldPrefix = "aqua-tank:1:"
    /// The swimmers' genomes, at most `limit` of them.
    var genomes: [Genome]
    static let limit = 12

    /// Seed from a tank: the living swimmers, the longest-lived-line first if there are too many.
    init(from eco: Ecosystem) {
        let alive = eco.lives.map { eco.record[$0.id] }.compactMap { $0 }
        let pick = alive.isEmpty ? eco.record.values.sorted { $0.id < $1.id } : alive.sorted { $0.id < $1.id }
        genomes = Array(pick.map(\.genome).suffix(TankSeed.limit))
    }

    init(genomes: [Genome]) { self.genomes = Array(genomes.prefix(TankSeed.limit)) }

    /// The text to send: a short prefix then the genomes, compressed.
    func code() -> String {
        guard let json = try? JSONEncoder().encode(self),
              let packed = try? (json as NSData).compressed(using: .lzfse) as Data else { return "" }
        return TankSeed.prefix + packed.base64EncodedString()
    }

    /// Reads a code made by `code()`. Nil for anything else, including damaged or empty ones.
    init?(code text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let prefix = [TankSeed.prefix, TankSeed.oldPrefix].first(where: { t.hasPrefix($0) }),
              let packed = Data(base64Encoded: String(t.dropFirst(prefix.count))),
              let json = try? (packed as NSData).decompressed(using: .lzfse) as Data,
              let seed = try? JSONDecoder().decode(TankSeed.self, from: json),
              !seed.genomes.isEmpty, seed.genomes.count <= TankSeed.limit,
              seed.genomes.allSatisfy({ $0.halfWidth.count == Genome.nodeCount }) else { return nil }
        self = seed
    }
}

extension Ecosystem {
    /// A new tank that begins with the seed's swimmers.
    init(walls: SIMD2<Float>, settings: Settings = Settings(), seed: TankSeed, rngSeed: UInt64 = 1,
         prepare: ((inout Creature) -> Void)? = nil) {
        self.init(walls: walls, settings: settings, founders: seed.genomes, seed: rngSeed, prepare: prepare)
    }
}
