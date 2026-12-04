import MetalKit
import UIKit
import ImageIO
import UniformTypeIdentifiers
import WidgetKit

// Must match the Metal structs byte for byte (see Fluid.metal).
/// What the body shader needs to paint one fish; matches `BodyLook` in Fluid.metal.
struct BodyLook {
    var tint: SIMD4<Float>
    var pattern: SIMD4<Float>
    var accent: SIMD4<Float>
    var night: SIMD4<Float>   // x: how dark the water is (0 day .. 1 night)
}

struct SimParams {
    var gridSize: SIMD2<Float>
    var dt: Float
    var time: Float
    var vorticity: Float
    var buoyancy: Float
    var velocityKeep: Float
    var dyeKeep: Float
    var heatKeep: Float
    var scentKeep: Float
    var daylight: Float = 1     // 0 night .. 1 noon
    var senses: Float = 0       // 1 = show the warmth, scent and current the swimmers feel
}

struct Splat {
    var pos: SIMD2<Float>
    var force: SIMD2<Float>
    var color: SIMD3<Float>
    var radius: Float
    var heat: Float
    var scent: Float = 0
}

/// Two textures that take turns being read and written.
private struct PingPong {
    var read: MTLTexture
    var write: MTLTexture
    mutating func swap() { (read, write) = (write, read) }
}

/// Frame timing, measured on the GPU.
struct TankStats {
    var gpuMilliseconds: Double = 0
    var framesPerSecond: Double = 0
    var grid = ""
    /// The living tank: how many creatures and algae pellets, the newest generation, births and
    /// deaths so far, and the share of all nutrient that is dissolved in the water.
    var population = 0
    var food = 0
    var generation = 0
    var births = 0
    var deaths = 0
    var dissolved: Double = 0
    /// Swimmers alive with the hunter gene on, and swimmers eaten by a hunter since the tank opened.
    var hunters = 0
    var eaten = 0
    /// True for a short while after the hunter visitor arrives.
    var visitorJustArrived = false
    /// True for a few seconds after a hunter has eaten a swimmer.
    var biteJustHappened = false
    /// True for a few seconds after a swimmer is born with the hunter gene switched on.
    var hunterJustBorn = false
    /// 0 (night) to 1 (noon) and the clock of the tank's day.
    var sun: Double = 1
    var dayPhase = ""
}

/// The water: a fluid simulation stepped once per frame on the GPU, then drawn.
final class Tank: NSObject, MTKViewDelegate {
    static let columns = 192
    static let pressureIterations = 40
    static let speckCount = 6000

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private var pipelines: [String: MTLComputePipelineState] = [:]
    private var waterPipeline: MTLRenderPipelineState!
    private var speckPipeline: MTLRenderPipelineState!
    private var bodyPipeline: MTLRenderPipelineState!
    private var finPipeline: MTLRenderPipelineState!
    private var foodPipeline: MTLRenderPipelineState!
    private var haloPipeline: MTLRenderPipelineState!
    private var plantPipeline: MTLRenderPipelineState!
    private let plantBlades = Plants.make()

    var width = 0, height = 0
    weak var hostView: MTKView?
    private var velocity: PingPong!
    private var dye: PingPong!
    private var heat: PingPong!
    private var pressure: PingPong!
    private var divergenceTex: MTLTexture!
    private var curlTex: MTLTexture!
    private var specks: MTLBuffer!

    var time: Float = 0
    private var pending: [Splat] = []
    private let demo = ProcessInfo.processInfo.arguments.contains("-demo")
    /// `-dry`: the creatures feel no water, so they can only wriggle in place.
    private let dry = ProcessInfo.processInfo.arguments.contains("-dry")
    /// `-blind`: the creatures' noses are blocked, so they can't smell food.
    private let blind = ProcessInfo.processInfo.arguments.contains("-blind")
    /// `-hunterSoon`: the hunter visitor swims in after 15 seconds instead of half an hour, so a
    /// bite can be watched right away.
    private let hunterSoon = ProcessInfo.processInfo.arguments.contains("-hunterSoon")
    /// `-inspectSoon`: after 8 real seconds, act as if a finger were held on the hungriest swimmer, so the
    /// note that names it, the ring, and (soon after) how it died can be seen without touching the screen.
    private let inspectSoon = ProcessInfo.processInfo.arguments.contains("-inspectSoon")
    /// `-inspectEldest` (with `-inspectSoon`): pick the swimmer with the fullest life so far (most
    /// children and hunts, then oldest) instead of the hungriest, so a long life story can be seen.
    private let inspectEldest = ProcessInfo.processInfo.arguments.contains("-inspectEldest")
    private var inspectDone = false
    private let inspectStart = CACurrentMediaTime()
    /// `-maxFood N`: the most algae pellets the light can keep in the water at once, for trying
    /// other caps without a rebuild.
    private let maxFood = UserDefaults.standard.integer(forKey: "maxFood")

    /// Everything alive in the tank, and the nutrient it lives on.
    var ecosystem: Ecosystem?
    /// Where the swimmers have been lately, for the trails view.
    private(set) var trails: TrailLog = {
        var t = TrailLog()
        // `-trailsOn` also notes every second, so trails show up right away.
        if ProcessInfo.processInfo.arguments.contains("-trailsOn") { t.interval = 1 }
        return t
    }()
    /// The water at each creature's sample points (nodes, then nostrils), read back from the GPU
    /// a frame or two late, by creature id: velocity, warmth, scent.
    private var feel: [Int: [SIMD4<Float>]] = [:]
    /// The water's velocity at each pellet, read back the same way.
    private var waterAtFood: [SIMD2<Float>] = []
    private var births = 0
    private var deaths = 0
    private var eatenCount = 0
    private var visitorArrival: Date?
    private var lastBiteDate: Date?
    private let haptics = TankHaptics()
    private var newHunterDate: Date?
    private var biteMarks: [(pos: SIMD2<Float>, date: Date)] = []

    /// Per frame, in milliseconds: GPU time stepping the water, GPU time drawing it, and main-thread
    /// time building the frame (the creatures' lives plus encoding).
    private var waterTimes: [Double] = []
    private var drawTimes: [Double] = []
    private var cpuTimes: [Double] = []
    private var frameStamps: [CFTimeInterval] = []
    var onStats: ((TankStats) -> Void)?
    private var thermal = ProcessInfo.ThermalState.nominal
    /// `-icon`: run the tank fast and photograph a creature for the app icon (TankIcon.swift).
    let iconMode = ProcessInfo.processInfo.arguments.contains("-icon")
    /// Called on the main thread after each step's water has been read back.
    var onStepDone: (() -> Void)?
    var iconSeed: Int { UserDefaults.standard.integer(forKey: "iconSeed") }

    init?(view: MTKView) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else { return nil }
        self.device = device
        self.queue = queue
        super.init()

        for name in ["advect", "addForces", "addDyeAndHeat", "curl", "vorticityForce",
                     "divergence", "jacobi", "subtractGradient", "moveSpecks", "sampleWater"] {
            guard let fn = library.makeFunction(name: name),
                  let state = try? device.makeComputePipelineState(function: fn) else { return nil }
            pipelines[name] = state
        }

        view.device = device
        hostView = view
        if !iconMode {
            // A first picture soon after opening, then one every few minutes while the app is open.
            Timer.scheduledTimer(withTimeInterval: 240, repeats: true) { [weak self] _ in if let v = self?.hostView { self?.saveWidgetPictures(view: v) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in if let v = self?.hostView { self?.saveWidgetPictures(view: v) } }
        }
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 60
        view.delegate = self
        if iconMode {
            view.isPaused = true
            view.enableSetNeedsDisplay = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self, weak view] in
                if let self, let view { self.startIconRun(view: view) }
            }
        }

        let water = MTLRenderPipelineDescriptor()
        water.vertexFunction = library.makeFunction(name: "fullscreenVertex")
        water.fragmentFunction = library.makeFunction(name: "waterFragment")
        water.colorAttachments[0].pixelFormat = view.colorPixelFormat

        let speck = MTLRenderPipelineDescriptor()
        speck.vertexFunction = library.makeFunction(name: "speckVertex")
        speck.fragmentFunction = library.makeFunction(name: "speckFragment")
        speck.colorAttachments[0].pixelFormat = view.colorPixelFormat
        let blend = speck.colorAttachments[0]!
        blend.isBlendingEnabled = true
        blend.sourceRGBBlendFactor = .one
        blend.destinationRGBBlendFactor = .oneMinusSourceAlpha
        blend.sourceAlphaBlendFactor = .one
        blend.destinationAlphaBlendFactor = .oneMinusSourceAlpha

        let body = MTLRenderPipelineDescriptor()
        body.vertexFunction = library.makeFunction(name: "bodyVertex")
        body.fragmentFunction = library.makeFunction(name: "bodyFragment")
        body.colorAttachments[0].pixelFormat = view.colorPixelFormat
        let bodyBlend = body.colorAttachments[0]!
        bodyBlend.isBlendingEnabled = true
        bodyBlend.sourceRGBBlendFactor = .one
        bodyBlend.destinationRGBBlendFactor = .oneMinusSourceAlpha
        bodyBlend.sourceAlphaBlendFactor = .one
        bodyBlend.destinationAlphaBlendFactor = .oneMinusSourceAlpha

        let fin = MTLRenderPipelineDescriptor()
        fin.vertexFunction = library.makeFunction(name: "finVertex")
        fin.fragmentFunction = library.makeFunction(name: "finFragment")
        fin.colorAttachments[0] = body.colorAttachments[0]

        let pellet = MTLRenderPipelineDescriptor()
        pellet.vertexFunction = library.makeFunction(name: "foodVertex")
        pellet.fragmentFunction = library.makeFunction(name: "foodFragment")
        pellet.colorAttachments[0].pixelFormat = view.colorPixelFormat
        let pelletBlend = pellet.colorAttachments[0]!
        pelletBlend.isBlendingEnabled = true
        pelletBlend.sourceRGBBlendFactor = .one
        pelletBlend.destinationRGBBlendFactor = .oneMinusSourceAlpha
        pelletBlend.sourceAlphaBlendFactor = .one
        pelletBlend.destinationAlphaBlendFactor = .oneMinusSourceAlpha

        let plant = MTLRenderPipelineDescriptor()
        plant.vertexFunction = library.makeFunction(name: "plantVertex")
        plant.fragmentFunction = library.makeFunction(name: "plantFragment")
        plant.colorAttachments[0].pixelFormat = view.colorPixelFormat
        let plantBlend = plant.colorAttachments[0]!
        plantBlend.isBlendingEnabled = true
        plantBlend.sourceRGBBlendFactor = .one
        plantBlend.destinationRGBBlendFactor = .oneMinusSourceAlpha
        plantBlend.sourceAlphaBlendFactor = .one
        plantBlend.destinationAlphaBlendFactor = .oneMinusSourceAlpha

        let halo = MTLRenderPipelineDescriptor()
        halo.vertexFunction = library.makeFunction(name: "foodVertex")
        halo.fragmentFunction = library.makeFunction(name: "haloFragment")
        halo.colorAttachments[0].pixelFormat = view.colorPixelFormat
        let haloBlend = halo.colorAttachments[0]!
        haloBlend.isBlendingEnabled = true
        haloBlend.sourceRGBBlendFactor = .one
        haloBlend.destinationRGBBlendFactor = .oneMinusSourceAlpha
        haloBlend.sourceAlphaBlendFactor = .one
        haloBlend.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let hp = try? device.makeRenderPipelineState(descriptor: halo) else { return nil }
        haloPipeline = hp

        guard let w = try? device.makeRenderPipelineState(descriptor: water),
              let pl = try? device.makeRenderPipelineState(descriptor: plant),
              let s = try? device.makeRenderPipelineState(descriptor: speck),
              let b = try? device.makeRenderPipelineState(descriptor: body),
              let f = try? device.makeRenderPipelineState(descriptor: pellet),
              let fp = try? device.makeRenderPipelineState(descriptor: fin) else { return nil }
        finPipeline = fp
        waterPipeline = w
        speckPipeline = s
        bodyPipeline = b
        foodPipeline = f
        plantPipeline = pl
    }

    // MARK: Grid

    func makeGrid(for size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let w = Self.columns
        let h = max(64, Int((Double(w) * Double(size.height / size.width)).rounded()))
        guard w != width || h != height else { return }
        width = w
        height = h

        func texture() -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
            d.usage = [.shaderRead, .shaderWrite, .renderTarget]
            d.storageMode = .private
            return device.makeTexture(descriptor: d)!
        }
        velocity = PingPong(read: texture(), write: texture())
        dye = PingPong(read: texture(), write: texture())
        heat = PingPong(read: texture(), write: texture())
        pressure = PingPong(read: texture(), write: texture())
        divergenceTex = texture()
        curlTex = texture()

        var points = [SIMD2<Float>](repeating: .zero, count: Self.speckCount)
        for i in points.indices {
            points[i] = SIMD2(Float.random(in: 1..<Float(w - 1)), Float.random(in: 1..<Float(h - 1)))
        }
        specks = device.makeBuffer(bytes: points, length: MemoryLayout<SIMD2<Float>>.stride * points.count, options: .storageModeShared)

        // The founders: slightly different copies of milestone 3's swimmer, and the rest of the
        // tank's nutrient dissolved in the water, where light will grow it into algae.
        let (dry, blind) = (dry, blind)
        var settings = Ecosystem.Settings()
        settings.strangersBelow = 3
        settings.winterPull = 16   // winter costs more for bigger-than-founder bodies, so winter's breeders run slimmer (AQUA.md, 2026-12-02)
        settings.hunterVisitEvery = 7200   // a saved tank with no hunter gets a visiting one (AQUA.md, 2026-11-17)
        settings.hunterVisitorAfter = hunterSoon ? 15 : 1800   // one hunter swims in after half an hour of steady tank
        if iconMode { settings.dayLength = 0 }   // the icon is a daylight photograph
        if maxFood > 0 { settings.maxFood = maxFood }
        print("[Aqua] tank \(w)×\(h) · algae cap \(settings.maxFood)\(dry ? " · dry" : "")\(blind ? " · blind" : "")")
        ecosystem = Ecosystem(walls: SIMD2(Float(w), Float(h)), settings: settings,
                              seed: iconSeed > 0 ? UInt64(iconSeed) : UInt64.random(in: 1...UInt64.max)) { c in
            c.body.inWater = !dry
            if blind { c.numbed = [.scentLeft, .scentRight] }
        }
        feel = [:]
        waterAtFood = []
        births = 0
        deaths = 0
        eatenCount = 0
        if !iconMode { resumeSavedTank(settings: settings, prepare: { c in
            c.body.inWater = !dry
            if blind { c.numbed = [.scentLeft, .scentRight] }
        }) }

        // New textures start as garbage: clear them.
        if let cb = queue.makeCommandBuffer() {
            for t in [velocity.read, velocity.write, dye.read, dye.write, heat.read, heat.write,
                      pressure.read, pressure.write, divergenceTex!, curlTex!] {
                let pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = t
                pass.colorAttachments[0].loadAction = .clear
                pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
                pass.colorAttachments[0].storeAction = .store
                cb.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
            }
            cb.commit()
        }
    }

    /// A word for the time of day: from brightness (0 night ... 1 noon) and whether it is getting lighter.
    static func phaseName(brightness b: Float, rising: Bool) -> String {
        if b > 0.75 { return "day" }
        if b < 0.25 { return "night" }
        return rising ? "dawn" : "dusk"
    }

    // MARK: Saving

    /// Where the tank is written. Brains grew from 98 to 110 connections when swimmers began to feel
    /// each other, and an app from before that stops dead on a 110-connection brain, so this version
    /// writes its own file and leaves the old one alone: going back to an older build opens the last
    /// tank that build saved instead of crashing.
    static let saveURL = URL.applicationSupportDirectory.appending(path: "tank-2.json")
    /// The file older builds write (98-connection brains). Read once if there is no newer save yet.
    static let olderSaveURL = URL.applicationSupportDirectory.appending(path: "tank.json")
    /// The newest save this build can open: its own file first, then the older one.
    static func savedData() -> Data? {
        (try? Data(contentsOf: saveURL)) ?? (try? Data(contentsOf: olderSaveURL))
    }
    /// Called on the main thread when a saved tank has been brought up to date.
    var onAway: ((AwaySummary) -> Void)?
    /// While a saved tank catches up: how far along (0...1) and over how many seconds away; nil when live.
    var onCatchUp: ((Float?, Float) -> Void)?
    /// The saved tank's family record, readable while it catches up (the live tank is empty then).
    private(set) var restoring: (record: [Int: LifeRecord], time: Float)?

    /// Takes a picture of the tank for each widget size and puts it in the shared folder. Draws with the
    /// ordinary shaders, so it must run while the app is on screen (not once it is in the background).
    func saveWidgetPictures(view: MTKView) {
        guard !iconMode, width > 0, let eco = ecosystem, eco.population > 0 else { return }
        // Centre on the best-fed swimmer (or the middle of the tank).
        let best = eco.lives.max { $0.energy < $1.energy }
        let c = best.map { $0.creature.body.position[Genome.nodeCount / 2] } ?? SIMD2(eco.walls.x / 2, eco.walls.y / 2)
        for (name, w, h, cells) in [("small", 480, 480, 46.0), ("medium", 1000, 470, 92.0)] as [(String, Int, Int, Double)] {
            let s = Double(w) / min(cells, Double(width))
            let cx = min(max(Double(c.x), Double(w) / s / 2), Double(width) - Double(w) / s / 2)
            let cy = min(max(Double(c.y), Double(h) / s / 2), Double(height) - Double(h) / s / 2)
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            d.usage = [.renderTarget]; d.storageMode = .shared
            guard let tex = device.makeTexture(descriptor: d), let url = TankStatus.pictureURL(name) else { continue }
            let vp = MTLViewport(originX: Double(w) / 2 - cx * s, originY: Double(h) / 2 - cy * s,
                                 width: Double(width) * s, height: Double(height) * s, znear: 0, zfar: 1)
            step(view: view, render: false, shot: IconShot(texture: tex, viewport: vp, pixelsPerCell: s))
            var bytes = [UInt8](repeating: 0, count: w * h * 4)
            tex.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            let info = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue))
            if let provider = CGDataProvider(data: Data(bytes) as CFData),
               let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info, provider: provider,
                                   decode: nil, shouldInterpolate: true, intent: .defaultIntent),
               let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, image, nil)
                CGImageDestinationFinalize(dest)
            }
        }
        WidgetCenter.shared.reloadAllTimelines()
        print("[Aqua] widget pictures saved")
    }

    /// The whole tank as it is right now, as a picture (for sharing). About 1200 px wide.
    func wholeTankPicture(view: MTKView) -> UIImage? {
        guard !iconMode, width > 0, height > 0, ecosystem != nil else { return nil }
        let w = 1200, h = max(1, Int((Double(w) * Double(height) / Double(width)).rounded()))
        let s = Double(w) / Double(width)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget]; d.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: d) else { return nil }
        let vp = MTLViewport(originX: 0, originY: 0, width: Double(w), height: Double(h), znear: 0, zfar: 1)
        step(view: view, render: false, shot: IconShot(texture: tex, viewport: vp, pixelsPerCell: s))
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        tex.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let info = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue))
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info, provider: provider,
                                  decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        let base = UIImage(cgImage: image)
        guard let eco = ecosystem else { return base }
        let gen = eco.lives.map(\.generation).max() ?? 0
        let hunters = eco.lives.filter { $0.genome.hunter > 0.5 }.count
        var caption = "Aqua · \(eco.population) alive · generation \(gen)"
        if hunters > 0 { caption += " · \(hunters) hunter\(hunters == 1 ? "" : "s")" }
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        return UIGraphicsImageRenderer(size: base.size, format: fmt).image { _ in
            base.draw(at: .zero)
            let font = UIFont.systemFont(ofSize: 34, weight: .medium)
            let shadow = NSShadow(); shadow.shadowColor = UIColor.black.withAlphaComponent(0.8)
            shadow.shadowBlurRadius = 6; shadow.shadowOffset = .zero
            (caption as NSString).draw(at: CGPoint(x: 36, y: base.size.height - 36 - font.lineHeight),
                withAttributes: [.font: font, .foregroundColor: UIColor.white.withAlphaComponent(0.85), .shadow: shadow])
        }
    }

    /// The current tank as a text code, for sending to someone.
    func seedCode() -> String? {
        guard let eco = ecosystem, eco.population > 0 else { return nil }
        return TankSeed(from: eco).code()
    }

    /// Replaces the tank with a fresh one that begins from the code's swimmers. False if the text isn't a tank code.
    @discardableResult
    func startFromCode(_ text: String) -> Bool {
        guard let seed = TankSeed(code: text), let old = ecosystem else { return false }
        ecosystem = Ecosystem(walls: old.walls, settings: old.settings, seed: seed,
                              rngSeed: UInt64.random(in: 1...UInt64.max)) { c in
            c.body.inWater = !self.dry
        }
        feel = [:]; waterAtFood = []; births = 0; deaths = 0; eatenCount = 0
        saveNow()
        return true
    }

    /// Adds the code's swimmers beside the ones already here, each as the start of a line named "Guest".
    /// Returns how many arrived (0 if the text isn't a tank code or the tank has no nutrient to spare).
    @discardableResult
    func addGuests(fromCode text: String) -> Int {
        guard let seed = TankSeed(code: text), var eco = ecosystem else { return 0 }
        let ids = eco.addGuests(seed.genomes)
        ecosystem = eco
        for (k, id) in ids.enumerated() { LineageNames.set(ids.count > 1 ? "Guest \(k + 1)" : "Guest", forFounder: id) }
        if !ids.isEmpty { saveNow() }
        return ids.count
    }

    /// Writes the tank down so it can carry on after the app closes.
    func saveNow() {
        guard !iconMode, let eco = ecosystem, eco.population > 0 else { print("[Aqua] nothing to save"); return }
        do {
            try FileManager.default.createDirectory(at: Self.saveURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(eco.saved(followed: followed)).write(to: Self.saveURL, options: .atomic)
            let previous = TankStatus.read()
            let gen = eco.lives.map(\.generation).max() ?? 0
            let hunters = eco.lives.filter { $0.genome.hunter > 0.5 }.count
            var status = TankStatus(alive: eco.population, generation: gen,
                       born: 0, savedAt: Date().timeIntervalSince1970,
                       hunters: hunters,
                       season: eco.seasonName.isEmpty ? nil : eco.seasonName)
            status.event = TankStatus.newEvent(previous: previous, alive: eco.population, hunters: hunters, generation: gen) ?? previous?.event
            status.write()
            print("[Aqua] tank saved (\(eco.population) alive)")
        } catch { print("[Aqua] could not save the tank: \(error)") }
    }

    /// If a save from this tank size exists, replaces the fresh tank with it, run forward over the
    /// time since (off the main thread; the tank is empty until that finishes).
    private func resumeSavedTank(settings: Ecosystem.Settings, prepare: @escaping (inout Creature) -> Void) {
        guard let data = Self.savedData(),
              let saved = try? JSONDecoder().decode(SavedTank.self, from: data),
              saved.walls == ecosystem?.walls else { return }
        guard var eco = Ecosystem(restoring: saved, settings: settings, prepare: prepare) else { return }
        let away = Float(max(0, Date().timeIntervalSince1970 - saved.savedAt))
        ecosystem = nil
        restoring = (eco.record, eco.time)
        let span = min(away, 3600)
        if away > 5 { onCatchUp?(0, span) }
        let kidsBefore = saved.followed.flatMap { eco.record[$0]?.children } ?? 0
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var summary = away > 5 ? eco.catchUp(seconds: away, progress: { fraction in
                DispatchQueue.main.async { self?.onCatchUp?(fraction, span) }
            }) : nil
            if let id = saved.followed { summary?.yourSwimmer = eco.whileAway(of: id, childrenBefore: kidsBefore) }
            DispatchQueue.main.async {
                self?.restoring = nil
                self?.onCatchUp?(nil, span)
                self?.ecosystem = eco
                // Pick up the swimmer followed last time: ring it again, or (if it died while away)
                // leave it set so the ring's watcher says how it ended.
                if let id = saved.followed, eco.record[id] != nil {
                    self?.followed = id
                    if let text = eco.describeSwimmer(id: id) { self?.onInspect?("Still following: " + text) }
                }
                print("[Aqua] tank restored after \(Int(away)) s: \(summary?.text ?? "no catch-up")")
                if let summary { self?.onAway?(summary) }
            }
        }
    }

    // MARK: Touch

    /// A finger moved through the water. Points are in grid cells; velocity in cells per second.
    func stir(at point: CGPoint, velocity v: CGVector, in viewSize: CGSize, color: SIMD3<Float>) {
        guard width > 0 else { return }
        let sx = Float(width) / Float(viewSize.width), sy = Float(height) / Float(viewSize.height)
        var force = SIMD2(Float(v.dx) * sx, Float(v.dy) * sy) * 0.18
        let limit: Float = 120
        if simd_length(force) > limit { force = simd_normalize(force) * limit }
        pending.append(Splat(pos: SIMD2(Float(point.x) * sx, Float(point.y) * sy), force: force,
                             color: color * 0.35, radius: 5.5, heat: 0))
    }

    /// Called on the main thread with a line about the swimmer that was held.
    var onInspect: ((String) -> Void)?

    /// Show the water as the swimmers feel it: warmth, scent and current.
    var showSenses = ProcessInfo.processInfo.arguments.contains("-sensesOn")
    /// The swimmer last held, marked with a ring until it dies (then the screen says how).
    var followed: Int?

    /// Holding a finger on a swimmer asks it who it is. Holding open water lets go of the one followed.
    func inspect(at point: CGPoint, in viewSize: CGSize) {
        guard width > 0, let e = ecosystem else { return }
        let sx = Float(width) / Float(viewSize.width), sy = Float(height) / Float(viewSize.height)
        guard let id = e.swimmer(near: SIMD2(Float(point.x) * sx, Float(point.y) * sy)),
              let text = e.describeSwimmer(id: id) else {
            if followed != nil {
                followed = nil
                onInspect?("Let go")
            }
            return
        }
        followed = id
        onInspect?(text)
    }

    /// A tap drops a food pellet there.
    func dropFood(at point: CGPoint, in viewSize: CGSize) {
        guard width > 0 else { return }
        let sx = Float(width) / Float(viewSize.width), sy = Float(height) / Float(viewSize.height)
        dropFood(at: SIMD2(Float(point.x) * sx, Float(point.y) * sy))
    }

    private func dropFood(at p: SIMD2<Float>) {
        ecosystem?.dropFood(at: p)
    }

    // MARK: Frame

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        makeGrid(for: size)
    }

    func draw(in view: MTKView) {
        if iconMode { return }   // `-icon` drives the tank itself (TankIcon.swift)
        if width == 0 { makeGrid(for: view.drawableSize) }
        step(view: view)
    }

    /// One 1/60 s step of the whole tank. Normally it draws to the screen; the icon run (TankIcon.swift)
    /// steps without drawing (`render: false`), or draws a square crop into its own picture (`shot`).
    func step(view: MTKView, render: Bool = true, shot: IconShot? = nil) {
        // Two command buffers, so the GPU time of simulating the water and of drawing it can be
        // told apart: `waterCB` steps the fluid, `cb` draws and presents.
        guard width > 0, let waterCB = queue.makeCommandBuffer(), let cb = queue.makeCommandBuffer() else { return }
        var drawable: CAMetalDrawable?
        var pass: MTLRenderPassDescriptor?
        if let shot {
            pass = MTLRenderPassDescriptor()
            pass?.colorAttachments[0].texture = shot.texture
            pass?.colorAttachments[0].storeAction = .store
        } else if render {
            drawable = view.currentDrawable
            pass = view.currentRenderPassDescriptor
            if drawable == nil || pass == nil { return }
        }
        let cpuStart = CACurrentMediaTime()

        let dt: Float = 1.0 / 60.0
        time += dt
        var params = SimParams(gridSize: SIMD2(Float(width), Float(height)), dt: dt, time: time,
                               vorticity: 18, buoyancy: 26,
                               velocityKeep: 0.999, dyeKeep: 0.994, heatKeep: 0.994, scentKeep: 0.998,
                               daylight: ecosystem?.brightness ?? 1,
                               senses: showSenses && shot == nil ? 1 : 0)
        // The creatures move by pushing the water; the water gets that push back.
        var splats = ambientSources() + stepLife(dt: dt) + pending
        pending.removeAll()
        var count = UInt32(splats.count)
        if splats.isEmpty { splats = [Splat(pos: .zero, force: .zero, color: .zero, radius: 1, heat: 0)] }
        guard let splatBuffer = device.makeBuffer(bytes: splats, length: MemoryLayout<Splat>.stride * splats.count,
                                                  options: .storageModeShared) else { return }

        guard let enc = waterCB.makeComputeCommandEncoder() else { return }
        let grid = MTLSize(width: width, height: height, depth: 1)
        func run(_ name: String, textures: [MTLTexture], size: MTLSize = grid, setup: (MTLComputeCommandEncoder) -> Void = { _ in }) {
            let state = pipelines[name]!
            enc.setComputePipelineState(state)
            for (i, t) in textures.enumerated() { enc.setTexture(t, index: i) }
            setup(enc)
            let tw = state.threadExecutionWidth
            let th = max(1, state.maxTotalThreadsPerThreadgroup / tw)
            enc.dispatchThreads(size, threadsPerThreadgroup: MTLSize(width: tw, height: size.height > 1 ? min(th, 8) : 1, depth: 1))
        }
        let withParams: (MTLComputeCommandEncoder) -> Void = { $0.setBytes(&params, length: MemoryLayout<SimParams>.stride, index: 0) }
        let withSplats: (MTLComputeCommandEncoder) -> Void = { e in
            e.setBytes(&params, length: MemoryLayout<SimParams>.stride, index: 0)
            e.setBuffer(splatBuffer, offset: 0, index: 1)
            e.setBytes(&count, length: 4, index: 2)
        }
        func advect(_ field: inout PingPong, by flow: MTLTexture, keep: Float) {
            var k = keep
            run("advect", textures: [flow, field.read, field.write]) { e in
                withParams(e); e.setBytes(&k, length: 4, index: 1)
            }
            field.swap()
        }

        // 1. Carry the velocity along itself.
        let flow = velocity.read
        advect(&velocity, by: flow, keep: params.velocityKeep)
        // 2. Push: fingers, warm water rising, the filter.
        run("addForces", textures: [velocity.read, heat.read, velocity.write], setup: withSplats)
        velocity.swap()
        // 3. Keep the swirls.
        run("curl", textures: [velocity.read, curlTex])
        run("vorticityForce", textures: [velocity.read, curlTex, velocity.write], setup: withParams)
        velocity.swap()
        // 4. Water doesn't compress: remove divergence.
        run("divergence", textures: [velocity.read, divergenceTex])
        for _ in 0..<Self.pressureIterations {
            run("jacobi", textures: [pressure.read, divergenceTex, pressure.write])
            pressure.swap()
        }
        run("subtractGradient", textures: [pressure.read, velocity.read, velocity.write])
        velocity.swap()
        // 5. Carry dye and warmth, then add new.
        let settled = velocity.read
        advect(&dye, by: settled, keep: params.dyeKeep)
        advect(&heat, by: settled, keep: 1)   // warmth and scent fade in addDyeAndHeat
        run("addDyeAndHeat", textures: [dye.read, dye.write, heat.read, heat.write], setup: withSplats)
        dye.swap()
        heat.swap()
        // 6. Specks ride the current.
        var speckCount = UInt32(Self.speckCount)
        enc.setBuffer(specks, offset: 0, index: 0)
        run("moveSpecks", textures: [velocity.read], size: MTLSize(width: Self.speckCount, height: 1, depth: 1)) { e in
            e.setBytes(&params, length: MemoryLayout<SimParams>.stride, index: 1)
            e.setBytes(&speckCount, length: 4, index: 2)
        }
        // 7. Read the water where each creature senses it and where the food is, for next frame.
        var samples: MTLBuffer?
        let lives = ecosystem?.lives ?? []
        let layout = lives.map { ($0.id, $0.creature.samplePoints) }
        let creaturePoints = layout.flatMap(\.1)
        let foodPoints = ecosystem?.food.map(\.position) ?? []
        let points = creaturePoints + foodPoints
        if !points.isEmpty,
           let pointBuffer = device.makeBuffer(bytes: points, length: MemoryLayout<SIMD2<Float>>.stride * points.count, options: .storageModeShared),
           let out = device.makeBuffer(length: MemoryLayout<SIMD4<Float>>.stride * points.count, options: .storageModeShared) {
            var n = UInt32(points.count)
            run("sampleWater", textures: [velocity.read, heat.read], size: MTLSize(width: Int(n), height: 1, depth: 1)) { e in
                e.setBuffer(pointBuffer, offset: 0, index: 0)
                e.setBuffer(out, offset: 0, index: 1)
                e.setBytes(&n, length: 4, index: 2)
            }
            samples = out
        }
        enc.endEncoding()

        // Draw the water, then the specks over it.
        // Pixels per grid cell on screen, and how much bigger a shot draws everything than that.
        let pointScale = shot.map { Float($0.pixelsPerCell) / Float(view.drawableSize.width / CGFloat(width)) } ?? 1
        pass?.colorAttachments[0].loadAction = shot == nil ? .dontCare : .clear
        if let pass, let r = cb.makeRenderCommandEncoder(descriptor: pass) {
            if let shot { r.setViewport(shot.viewport) }
            r.setRenderPipelineState(waterPipeline)
            r.setFragmentTexture(dye.read, index: 0)
            r.setFragmentTexture(heat.read, index: 1)
            r.setFragmentTexture(velocity.read, index: 2)
            r.setFragmentBytes(&params, length: MemoryLayout<SimParams>.stride, index: 0)
            r.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

            var pointSize = Float(2.4 * view.contentScaleFactor) * pointScale
            r.setRenderPipelineState(speckPipeline)
            r.setVertexBuffer(specks, offset: 0, index: 0)
            r.setVertexBytes(&params, length: MemoryLayout<SimParams>.stride, index: 1)
            r.setVertexBytes(&pointSize, length: 4, index: 2)
            r.drawPrimitives(type: .point, vertexStart: 0, vertexCount: Self.speckCount)

            if !foodPoints.isEmpty {
                var pelletSize = Float(7 * view.contentScaleFactor) * pointScale
                r.setRenderPipelineState(foodPipeline)
                r.setVertexBytes(foodPoints, length: MemoryLayout<SIMD2<Float>>.stride * foodPoints.count, index: 0)
                r.setVertexBytes(&params, length: MemoryLayout<SimParams>.stride, index: 1)
                r.setVertexBytes(&pelletSize, length: 4, index: 2)
                r.drawPrimitives(type: .point, vertexStart: 0, vertexCount: foodPoints.count)
            }

            // Plants stand in front of the sand, behind the swimmers.
            r.setRenderPipelineState(plantPipeline)
            r.setVertexBytes(plantBlades.shape, length: MemoryLayout<SIMD4<Float>>.stride * plantBlades.shape.count, index: 0)
            r.setVertexBytes(plantBlades.tint, length: MemoryLayout<SIMD4<Float>>.stride * plantBlades.tint.count, index: 1)
            r.setVertexBytes(&params, length: MemoryLayout<SimParams>.stride, index: 2)
            r.setVertexTexture(velocity.read, index: 0)
            r.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 2 * 15,
                             instanceCount: plantBlades.shape.count)

            // A red ring around each hunter's head, drawn under the bodies.
            let huntAt = ecosystem?.settings.huntAt ?? 0.5
            let heads = lives.filter { $0.genome.hunter >= huntAt }.compactMap { $0.creature.body.position.first }
            if !heads.isEmpty {
                var ringSize = Float(46 * view.contentScaleFactor) * pointScale
                r.setRenderPipelineState(haloPipeline)
                r.setVertexBytes(heads, length: MemoryLayout<SIMD2<Float>>.stride * heads.count, index: 0)
                r.setVertexBytes(&params, length: MemoryLayout<SimParams>.stride, index: 1)
                r.setVertexBytes(&ringSize, length: 4, index: 2)
                var fade: Float = 1
                r.setFragmentBytes(&fade, length: 4, index: 0)
                r.drawPrimitives(type: .point, vertexStart: 0, vertexCount: heads.count)
            }

            // A red ripple spreading from each recent bite, fading over 3 s.
            let nowDate = Date()
            biteMarks.removeAll { nowDate.timeIntervalSince($0.date) > 3.0 }
            for mark in biteMarks {
                let k = Float(nowDate.timeIntervalSince(mark.date) / 3.0)
                var size = Float((30 + 110 * k) * Float(view.contentScaleFactor)) * pointScale
                var fade = 1 - k
                var at = [mark.pos]
                r.setRenderPipelineState(haloPipeline)
                r.setVertexBytes(&at, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
                r.setVertexBytes(&params, length: MemoryLayout<SimParams>.stride, index: 1)
                r.setVertexBytes(&size, length: 4, index: 2)
                r.setFragmentBytes(&fade, length: 4, index: 0)
                r.drawPrimitives(type: .point, vertexStart: 0, vertexCount: 1)
            }

            r.setVertexBytes(&params, length: MemoryLayout<SimParams>.stride, index: 1)
            let full = ecosystem?.settings.breedAt ?? 1
            let b = ecosystem?.brightness ?? 1
            let t = min(1, max(0, b / 0.7))
            let nightness: Float = 1 - t * t * (3 - 2 * t)
            for life in lives {
                let g = life.genome
                // Each family line keeps roughly its colour; a hungry creature looks pale.
                // A hunter (gene past its threshold) is stained toward blood-red so it can be told apart.
                let stain: Float = g.hunter >= (ecosystem?.settings.huntAt ?? 0.5) ? 0.55 : 0
                let red = SIMD3<Float>(0.9, 0.18, 0.15)
                // Just after a bite the whole body flares bright, fading over a couple of seconds.
                let flash = max(0, 1 - ((ecosystem?.time ?? 0) - life.lastBite) / 2.5)
                let base = Self.color(hue: g.hue) * (1 - stain) + red * stain
                var look = BodyLook(tint: SIMD4(base + (SIMD3<Float>(1, 0.95, 0.75) - base) * (0.8 * flash), min(1, life.energy / full)),
                                    pattern: SIMD4(g.stripes, g.spots, g.shimmer, g.dorsal),
                                    accent: SIMD4(Self.color(hue: g.hue + g.accent), time),
                                    night: SIMD4(nightness, 0, 0, 0))
                // The fin goes first so the body covers its root.
                let finStrip = life.creature.body.dorsalFin(height: g.dorsal)
                r.setRenderPipelineState(finPipeline)
                r.setVertexBytes(finStrip, length: MemoryLayout<SIMD4<Float>>.stride * finStrip.count, index: 0)
                r.setFragmentBytes(&look, length: MemoryLayout<BodyLook>.stride, index: 0)
                r.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: finStrip.count)
                let strip = life.creature.body.outline()
                r.setRenderPipelineState(bodyPipeline)
                r.setVertexBytes(strip, length: MemoryLayout<SIMD4<Float>>.stride * strip.count, index: 0)
                r.setFragmentBytes(&look, length: MemoryLayout<BodyLook>.stride, index: 0)
                r.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: strip.count)
            }
            r.endEncoding()
        }

        waterCB.addCompletedHandler { [weak self] buffer in
            let ms = (buffer.gpuEndTime - buffer.gpuStartTime) * 1000
            var feel: [SIMD4<Float>] = []
            if let samples {
                let count = samples.length / MemoryLayout<SIMD4<Float>>.stride
                let p = samples.contents().bindMemory(to: SIMD4<Float>.self, capacity: count)
                feel = Array(UnsafeBufferPointer(start: p, count: count))
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.waterTimes.append(ms)
                let n = creaturePoints.count
                if feel.count == n + foodPoints.count {
                    var next: [Int: [SIMD4<Float>]] = [:]
                    var k = 0
                    for (id, pts) in layout {
                        next[id] = Array(feel[k..<(k + pts.count)])
                        k += pts.count
                    }
                    self.feel = next
                    // Pellets may have been eaten or grown since; only use the readings if they line up.
                    self.waterAtFood = feel[n...].map { SIMD2($0.x, $0.y) }
                }
                self.onStepDone?()
            }
        }
        waterCB.commit()
        if let drawable {
            cb.addCompletedHandler { [weak self] buffer in
                let ms = (buffer.gpuEndTime - buffer.gpuStartTime) * 1000
                DispatchQueue.main.async { self?.record(drawing: ms) }
            }
            cb.present(drawable)
            cb.commit()
        } else if shot != nil {
            cb.commit()
            cb.waitUntilCompleted()
        }
        cpuTimes.append((CACurrentMediaTime() - cpuStart) * 1000)
    }

    /// Every creature senses the water it last felt, thinks, moves, eats, and maybe breeds or
    /// dies; algae grows and sinks. Returns the creatures' pushes on the water and the food's
    /// scent, as splats.
    private func stepLife(dt: Float) -> [Splat] {
        guard var eco = ecosystem else { return [] }
        // The hungriest swimmer, so its end (usually starving) can be seen soon after.
        if inspectSoon, !inspectDone, CACurrentMediaTime() - inspectStart > 8,
           let first = inspectEldest
               ? eco.lives.min(by: { ($0.children + $0.eaten, -$0.born) > ($1.children + $1.eaten, -$1.born) })
               : eco.lives.min(by: { $0.energy < $1.energy }),
           let text = eco.describeSwimmer(id: first.id) {
            inspectDone = true
            followed = first.id
            DispatchQueue.main.async { [weak self] in self?.onInspect?(text) }
        }
        let walls = eco.walls
        let feel = feel
        let waterAtFood = waterAtFood.count == eco.food.count ? waterAtFood : []
        let sun = eco.sunlight
        let pushes = eco.step(dt: dt, around: { life in
            let n = life.creature.body.plan.nodeCount
            // A creature born this frame hasn't been measured yet: give it still, odourless water.
            guard let f = feel[life.id], f.count == n + 2 else {
                return Surroundings(water: Array(repeating: .zero, count: n), daylight: sun, walls: walls)
            }
            return Surroundings(water: f[0..<n].map { SIMD2($0.x, $0.y) },
                                scentLeft: f[n].w, scentRight: f[n + 1].w, warmth: f[0].z, daylight: sun, walls: walls)
        }, waterAtFood: waterAtFood)
        ecosystem = eco
        trails.note(time: eco.time, heads: eco.lives.map { ($0.id, $0.creature.body.position[0]) })
        var bites: [Splat] = []
        var sawBite = false, sawBirth = false
        defer { haptics.note(bite: sawBite, birth: sawBirth, at: TimeInterval(eco.time)) }
        for event in eco.events {
            switch event {
            case .born(let id, let parent):
                births += 1
                sawBirth = true
                let g = eco.record[id]?.generation ?? 0
                // A hunter born to a parent that was not one: its gene just switched on by mutation.
                let huntAt = eco.settings.huntAt
                if let kid = eco.lives.first(where: { $0.id == id }), kid.genome.hunter >= huntAt,
                   let mum = eco.lives.first(where: { $0.id == parent }), mum.genome.hunter < huntAt {
                    newHunterDate = Date()
                }
                print(String(format: "[Aqua] %.0f s: #%d born to #%d (generation %d) · %d alive", time, id, parent, g, eco.population))
            case .died(let id, let cause):
                deaths += 1
                if cause == .eaten { eatenCount += 1 }
                let age = (eco.record[id]?.died ?? 0) - (eco.record[id]?.born ?? 0)
                print(String(format: "[Aqua] %.0f s: #%d died (%@) at %.0f s old · %d alive", time, id, cause.rawValue, age, eco.population))
            case .ate:
                break
            case .visitor:
                visitorArrival = Date()
            case .bitten(let at):
                lastBiteDate = Date()
                sawBite = true
                biteMarks.append((at, Date()))
                // A cloud of blood that the currents carry off.
                bites.append(Splat(pos: at, force: .zero, color: SIMD3(0.9, 0.05, 0.05), radius: 7, heat: 0))
            }
        }

        // Spread each push over a small blob of water whose mass equals its area (one per cell),
        // so the water gains exactly the momentum the body lost.
        var splats: [Splat] = bites
        splats.reserveCapacity(eco.lives.count * Genome.nodeCount + eco.food.count)
        for life in eco.lives {
            guard let push = pushes[life.id] else { continue }
            let body = life.creature.body
            for i in push.indices {
                let radius = max(1.5, body.plan.halfWidth[i])
                splats.append(Splat(pos: body.position[i], force: push[i] / (Float.pi * radius * radius),
                                    color: .zero, radius: radius, heat: 0))
            }
        }
        for pellet in eco.food {
            splats.append(Splat(pos: pellet.position, force: .zero, color: .zero, radius: 2, heat: 0, scent: Pellet.scent))
        }
        return splats
    }

    /// What moves the water when nobody is touching it: a heater on the floor and the filter's outflow.
    private func ambientSources() -> [Splat] {
        let w = Float(width), h = Float(height)
        var sources: [Splat] = [
            // Heater: a slowly wandering warm spot on the floor.
            Splat(pos: SIMD2(w * (LineMap.heaterCentre + LineMap.heaterSway * sin(time * 0.21)), h - 4), force: .zero,
                  color: .zero, radius: 7, heat: 0.09),
            // Filter outflow: just under the surface on the right, pushing left.
            Splat(pos: SIMD2(w - 6, h * 0.07), force: SIMD2(-2.2, 0.35),
                  color: .zero, radius: 5, heat: 0),
        ]
        if demo {
            // For screenshots and tests: a finger circling with coloured dye.
            let a = time * 1.4
            let centre = SIMD2(w * 0.5, h * 0.55)
            let pos = centre + SIMD2(cos(a), sin(a)) * w * 0.22
            let vel = SIMD2(-sin(a), cos(a)) * 70
            let hue = time * 0.08
            sources.append(Splat(pos: pos, force: vel * 0.25,
                                 color: Self.color(hue: hue) * 0.12, radius: 6, heat: 0))
        }
        return sources
    }

    static func color(hue: Float) -> SIMD3<Float> {
        let h = (hue - floor(hue)) * 6
        let x = 1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)
        switch Int(h) {
        case 0: return SIMD3(1, x, 0)
        case 1: return SIMD3(x, 1, 0)
        case 2: return SIMD3(0, 1, x)
        case 3: return SIMD3(0, x, 1)
        case 4: return SIMD3(x, 0, 1)
        default: return SIMD3(1, 0, x)
        }
    }

    private func record(drawing ms: Double) {
        let now = CACurrentMediaTime()
        drawTimes.append(ms)
        frameStamps.append(now)
        frameStamps.removeAll { now - $0 > 1 }
        guard drawTimes.count >= 60 else { return }
        func mean(_ a: [Double]) -> Double { a.isEmpty ? 0 : a.reduce(0, +) / Double(a.count) }
        let (water, drawing, cpu) = (mean(waterTimes), mean(drawTimes), mean(cpuTimes))
        let eco = ecosystem
        let now2 = Date()
        let hunterBorn: Bool = newHunterDate.map { now2.timeIntervalSince($0) < 8 } ?? false
        let biteSeen: Bool = lastBiteDate.map { now2.timeIntervalSince($0) < 8 } ?? false
        let visitor: Bool = visitorArrival.map { now2.timeIntervalSince($0) < 20 } ?? false
        let huntCount: Int = eco.map { e in e.lives.filter { $0.genome.hunter >= e.settings.huntAt }.count } ?? 0
        let phase: String = eco.map { e in
            let p = Self.phaseName(brightness: e.brightness, rising: e.daylight(at: e.time + 1) > e.daylight)
            return e.seasonName.isEmpty ? p : "\(p) · \(e.seasonName)"
        } ?? ""
        let gpuMs: Double = water + drawing
        let fps = Double(frameStamps.count)
        let gridText = "\(width)×\(height)"
        let dissolved = Double((eco?.dissolved ?? 0) / (eco?.settings.totalNutrient ?? 1))
        let stats = TankStats(gpuMilliseconds: gpuMs,
                              framesPerSecond: fps,
                              grid: gridText,
                              population: eco?.population ?? 0, food: eco?.food.count ?? 0,
                              generation: eco?.highestGeneration ?? 0, births: births, deaths: deaths,
                              dissolved: dissolved,
                              hunters: huntCount,
                              eaten: eatenCount,
                              visitorJustArrived: visitor,
                              biteJustHappened: biteSeen,
                              hunterJustBorn: hunterBorn,
                              sun: Double(eco?.sunlight ?? 1.0),
                              dayPhase: phase)
        waterTimes.removeAll()
        drawTimes.removeAll()
        cpuTimes.removeAll()
        if ProcessInfo.processInfo.thermalState != thermal {
            thermal = ProcessInfo.processInfo.thermalState
            print("[Aqua] thermal state: \(Self.name(thermal))")
        }
        print(String(format: "[Aqua] GPU %.2f ms/frame (water %.2f, drawing %.2f) · CPU %.2f ms · %.0f fps · %d alive · %d algae · generation %d · %d born · %d died · %.0f%% dissolved%@%@",
                     stats.gpuMilliseconds, water, drawing, cpu, stats.framesPerSecond, stats.population, stats.food, stats.generation,
                     stats.births, stats.deaths, stats.dissolved * 100, dry ? " (dry)" : "", blind ? " (blind)" : ""))
        onStats?(stats)
    }

    static func name(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }
}

/// The plants rooted in the sand: a fixed arrangement (the same every launch) of clumps of
/// leaves. Their sway is drawn from the water itself, see `plantVertex` in Fluid.metal.
enum Plants {
    /// Per leaf: x (fraction of the width), height (fraction of the tank), half-width in cells, sway phase.
    /// And its colour and lean.
    static func make() -> (shape: [SIMD4<Float>], tint: [SIMD4<Float>]) {
        var seed: UInt64 = 0xA9_0A
        func rnd() -> Float {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Float((seed >> 33) & 0xFFFFFF) / Float(0xFFFFFF)
        }
        var shape: [SIMD4<Float>] = [], tint: [SIMD4<Float>] = []
        // (centre, leaves, tallest) for each clump; two tall kelp-like ones, the rest low tufts.
        let clumps: [(Float, Int, Float)] = [(0.07, 4, 0.30), (0.19, 3, 0.14), (0.33, 5, 0.17), (0.52, 3, 0.12),
                                             (0.66, 4, 0.36), (0.80, 5, 0.16), (0.93, 4, 0.24)]
        for (cx, n, tall) in clumps {
            let hue = rnd()
            for _ in 0..<n {
                let x = cx + (rnd() - 0.5) * 0.07
                let h = tall * (0.55 + 0.45 * rnd())
                let w: Float = tall > 0.2 ? 2.8 + 1.6 * rnd() : 1.3 + 0.8 * rnd()
                shape.append(SIMD4(x, h, w, rnd() * 6.28))
                tint.append(SIMD4(0.10 + 0.12 * hue, 0.42 + 0.25 * rnd(), 0.18 + 0.1 * hue, (rnd() - 0.5) * 1.2))
            }
        }
        return (shape, tint)
    }
}
