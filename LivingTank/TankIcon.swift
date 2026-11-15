import MetalKit
import UIKit
import ImageIO
import simd
import UniformTypeIdentifiers

// Aqua — the app icon, photographed from the tank.
//
// `-icon` runs the real tank (same water, same creatures, same drawing) as fast as the GPU will
// go, without showing it. After `-iconMinutes` of tank time (default 30) it picks well-fed
// descendants, centres each one, and draws the water around it into a square 1024×1024 picture
// with the ordinary shaders, saving PNGs to the app's Documents folder. `-iconSeed N` fixes the
// starting seed (the water on the GPU is not bit-for-bit repeatable, so the same seed gives the
// same founders, not the same moment). `-iconWindow N` is how many grid cells the picture spans.

/// Where to draw a shot: the target picture and the viewport that places the crop inside it.
struct IconShot {
    let texture: MTLTexture
    let viewport: MTLViewport
    let pixelsPerCell: Double
}

extension Tank {
    static let iconSize = 1024

    func startIconRun(view: MTKView) {
        let defaults = UserDefaults.standard
        let minutes = defaults.object(forKey: "iconMinutes") != nil ? defaults.double(forKey: "iconMinutes") : 30
        let window = defaults.object(forKey: "iconWindow") != nil ? defaults.double(forKey: "iconWindow") : 36
        let target = Float(minutes * 60)
        makeGrid(for: view.drawableSize)
        print("[Aqua-icon] running the tank for \(minutes) minutes, then photographing (window \(window) cells)")
        var nextShot = target
        var shotsTaken = 0
        let started = CACurrentMediaTime()
        onStepDone = { [weak self] in
            guard let self else { return }
            if self.time >= nextShot, shotsTaken < 6 {
                nextShot += 4
                shotsTaken += 1
                self.photograph(view: view, window: window)
            }
            if shotsTaken >= 6 {
                print(String(format: "[Aqua-icon] done in %.0f s", CACurrentMediaTime() - started))
                self.onStepDone = nil
                return
            }
            if Int(self.time * 60) % 3600 == 0 {
                print(String(format: "[Aqua-icon] tank time %.0f s · %d alive · generation %d", self.time, self.ecosystem?.population ?? 0, self.ecosystem?.highestGeneration ?? 0))
            }
            self.step(view: view, render: false)
        }
        step(view: view, render: false)
    }

    /// Picks up to two well-fed descendants away from the walls and shoots each, centred.
    private func photograph(view: MTKView, window: Double) {
        guard let eco = ecosystem else { return }
        let half = Float(window / 2)
        let full = eco.settings.breedAt
        let candidates = eco.lives
            .filter { life in
                let p = life.creature.body.position[Genome.nodeCount / 2]
                // Alone in the picture: no other body within the crop.
                let alone = !eco.lives.contains { other in
                    other.id != life.id && other.creature.body.position.contains { simd_distance($0, p) < half * 1.5 }
                }
                return life.generation >= 1 && life.energy / full > 0.6 && alone
                    && p.x > half && p.x < eco.walls.x - half && p.y > half && p.y < eco.walls.y - half
            }
            .sorted { (a: Life, b: Life) -> Bool in Self.looks(a.genome, energy: a.energy / full) > Self.looks(b.genome, energy: b.energy / full) }
            .prefix(2)
        for life in candidates {
            let body = life.creature.body
            let centre = (body.position[0] + body.position[Genome.nodeCount - 1]) / 2
            // Shoot a bigger square (1536) so the picture can be turned to put the fish on the
            // diagonal and still fill the 1024 frame. The fish spans ~65% of that diagonal.
            let n = 1536
            let length = (1..<Genome.nodeCount).reduce(Float(0)) { $0 + simd_distance(body.position[$1], body.position[$1 - 1]) }
            let s = 0.65 * 1024 * 2.0.squareRoot() / Double(max(length, 4))
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: n, height: n, mipmapped: false)
            d.usage = [.renderTarget]
            d.storageMode = .shared
            guard let tex = device.makeTexture(descriptor: d) else { continue }
            let viewport = MTLViewport(originX: Double(n) / 2 - Double(centre.x) * s, originY: Double(n) / 2 - Double(centre.y) * s,
                                       width: Double(width) * s, height: Double(height) * s, znear: 0, zfar: 1)
            step(view: view, render: false, shot: IconShot(texture: tex, viewport: viewport, pixelsPerCell: s))
            let heading = body.heading
            let name = String(format: "icon-s%d-t%.0f-id%d-g%d.png", iconSeed, time, life.id, life.generation)
            let h = body.heading
            // Texture y runs the same way as grid y (the viewport maps it straight), so the fish
            // points along atan2(h.y, h.x) in the picture; turn it to 45° (up and to the right).
            let angle = atan2(Double(h.y), Double(h.x))
            saveGraded(tex, as: name, turn: -(.pi / 4 - angle))
            print(String(format: "[Aqua-icon] saved %@ · creature #%d, generation %d, family of founder #%d, age %.0f s, energy %.0f%%, heading (%.2f, %.2f), seed %d, tank time %.0f s",
                         name, life.id, life.generation, eco.founder(of: life.id) ?? 0, life.age(at: eco.time),
                         life.energy / full * 100, heading.x, heading.y, iconSeed, time))
        }
    }

    /// A fish is prettier when it is fed, striped, spotted, shimmering and tall-finned.
    static func looks(_ g: Genome, energy: Float) -> Float {
        g.stripes * 1.2 + g.spots + g.shimmer * 1.2 + g.dorsal + g.accent * 0.5 + min(energy, 1.5) * 0.5
    }

    /// Turns the shot, crops it to 1024, and saves four gradings of it (A–D) as PNGs.
    private func saveGraded(_ tex: MTLTexture, as name: String, turn: Double) {
        let n = tex.width
        var bytes = [UInt8](repeating: 0, count: n * n * 4)
        tex.getBytes(&bytes, bytesPerRow: n * 4, from: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0)
        let info = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue))
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let raw = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info, provider: provider,
                                decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        for (i, look) in IconGrade.looks.enumerated() {
            let out = IconGrade.render(raw, turn: turn, look: look, size: Self.iconSize)
            let file = dir.appendingPathComponent(name.replacingOccurrences(of: ".png", with: "-\(look.name).png"))
            if let dest = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, out, nil)
                CGImageDestinationFinalize(dest)
            }
            _ = i
        }
    }
}
