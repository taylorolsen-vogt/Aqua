import MetalKit
import UIKit

// Must match the Metal structs byte for byte (see Fluid.metal).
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
    /// The swimmer's speed over the last second, in body lengths per second.
    var swimmerSpeed: Double = 0
    /// Food pellets eaten, and how long the last one took to find after it was dropped.
    var eaten = 0
    var lastFind: Double = 0
}

/// A food pellet: it sinks slowly, rides the current, and gives off scent until it is eaten.
struct Pellet {
    var position: SIMD2<Float>
    let dropped: Float
    /// Cells per second, downward, in still water.
    static let sinkSpeed: Float = 2.5
    /// Scent given to the water each frame.
    static let scent: Float = 0.05
    /// How close the mouth must come to eat it, in cells.
    static let biteReach: Float = 3
}

/// The water: a fluid simulation stepped once per frame on the GPU, then drawn.
final class Tank: NSObject, MTKViewDelegate {
    static let columns = 192
    static let pressureIterations = 40
    static let speckCount = 6000
    static let maxSplats = 64      // 64 × 48 bytes fits setBytes' 4 KB
    static let maxFood = 6

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private var pipelines: [String: MTLComputePipelineState] = [:]
    private var waterPipeline: MTLRenderPipelineState!
    private var speckPipeline: MTLRenderPipelineState!
    private var bodyPipeline: MTLRenderPipelineState!
    private var foodPipeline: MTLRenderPipelineState!

    private var width = 0, height = 0
    private var velocity: PingPong!
    private var dye: PingPong!
    private var heat: PingPong!
    private var pressure: PingPong!
    private var divergenceTex: MTLTexture!
    private var curlTex: MTLTexture!
    private var specks: MTLBuffer!

    private var time: Float = 0
    private var pending: [Splat] = []
    private let demo = ProcessInfo.processInfo.arguments.contains("-demo")
    /// `-dry`: the swimmer feels no water, so it can only wriggle in place.
    private let dry = ProcessInfo.processInfo.arguments.contains("-dry")
    /// `-blind`: the swimmer's nose is blocked, so it can't smell food.
    private let blind = ProcessInfo.processInfo.arguments.contains("-blind")

    private var creature: Creature?
    /// The water at each of the creature's sample points (nodes, then nostrils), read back from
    /// the GPU a frame or two late: velocity, warmth, scent.
    private var creatureFeel: [SIMD4<Float>] = []
    private var swimmerTrail: [(time: Float, centre: SIMD2<Float>)] = []
    private var food: [Pellet] = []
    /// The water's velocity at each pellet, read back like `creatureFeel`.
    private var waterAtFood: [SIMD2<Float>] = []
    private var eaten = 0
    private var lastFind: Float = 0
    private var nextDemoFood: Float = 3

    private var gpuTimes: [Double] = []
    private var frameStamps: [CFTimeInterval] = []
    var onStats: ((TankStats) -> Void)?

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
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 60
        view.delegate = self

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

        guard let w = try? device.makeRenderPipelineState(descriptor: water),
              let s = try? device.makeRenderPipelineState(descriptor: speck),
              let b = try? device.makeRenderPipelineState(descriptor: body),
              let f = try? device.makeRenderPipelineState(descriptor: pellet) else { return nil }
        waterPipeline = w
        speckPipeline = s
        bodyPipeline = b
        foodPipeline = f
    }

    // MARK: Grid

    private func makeGrid(for size: CGSize) {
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

        // One swimmer with the hand-wired first brain, set loose mid-tank heading left. It
        // steers itself now: away from the glass, toward the smell of food.
        var body = Swimmer(plan: .firstSwimmer, head: SIMD2(Float(w) * 0.42, Float(h) * 0.45), heading: SIMD2(-1, 0))
        body.inWater = !dry
        var fish = Creature(body: body, brain: .firstBrain)
        if blind { fish.numbed = [.scentLeft, .scentRight] }
        creature = fish
        creatureFeel = Array(repeating: .zero, count: fish.samplePoints.count)
        swimmerTrail = []
        food = []
        waterAtFood = []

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

    /// A tap drops a food pellet there.
    func dropFood(at point: CGPoint, in viewSize: CGSize) {
        guard width > 0 else { return }
        let sx = Float(width) / Float(viewSize.width), sy = Float(height) / Float(viewSize.height)
        dropFood(at: SIMD2(Float(point.x) * sx, Float(point.y) * sy))
    }

    private func dropFood(at p: SIMD2<Float>) {
        if food.count >= Self.maxFood { food.removeFirst() }
        food.append(Pellet(position: p, dropped: time))
    }

    // MARK: Frame

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        makeGrid(for: size)
    }

    func draw(in view: MTKView) {
        if width == 0 { makeGrid(for: view.drawableSize) }
        guard width > 0, let cb = queue.makeCommandBuffer(),
              let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor else { return }

        let dt: Float = 1.0 / 60.0
        time += dt
        var params = SimParams(gridSize: SIMD2(Float(width), Float(height)), dt: dt, time: time,
                               vorticity: 18, buoyancy: 26,
                               velocityKeep: 0.999, dyeKeep: 0.994, heatKeep: 0.994, scentKeep: 0.998)
        // The swimmer moves by pushing the water; the water gets that push back.
        let fixed = ambientSources() + stepFood(dt: dt) + stepCreature(dt: dt)
        var splats = fixed + pending.suffix(max(0, Self.maxSplats - fixed.count))
        pending.removeAll()
        var count = UInt32(splats.count)
        if splats.isEmpty { splats = [Splat(pos: .zero, force: .zero, color: .zero, radius: 1, heat: 0)] }

        guard let enc = cb.makeComputeCommandEncoder() else { return }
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
            e.setBytes(splats, length: MemoryLayout<Splat>.stride * splats.count, index: 1)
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
        // 7. Read the water where the creature senses it and where the food is, for next frame.
        var samples: MTLBuffer?
        let creaturePoints = creature?.samplePoints ?? []
        let foodPoints = food.map(\.position)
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
        pass.colorAttachments[0].loadAction = .dontCare
        if let r = cb.makeRenderCommandEncoder(descriptor: pass) {
            r.setRenderPipelineState(waterPipeline)
            r.setFragmentTexture(dye.read, index: 0)
            r.setFragmentTexture(heat.read, index: 1)
            r.setFragmentTexture(velocity.read, index: 2)
            r.setFragmentBytes(&params, length: MemoryLayout<SimParams>.stride, index: 0)
            r.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

            var pointSize = Float(2.4 * view.contentScaleFactor)
            r.setRenderPipelineState(speckPipeline)
            r.setVertexBuffer(specks, offset: 0, index: 0)
            r.setVertexBytes(&params, length: MemoryLayout<SimParams>.stride, index: 1)
            r.setVertexBytes(&pointSize, length: 4, index: 2)
            r.drawPrimitives(type: .point, vertexStart: 0, vertexCount: Self.speckCount)

            if !foodPoints.isEmpty {
                var pelletSize = Float(7 * view.contentScaleFactor)
                r.setRenderPipelineState(foodPipeline)
                r.setVertexBytes(foodPoints, length: MemoryLayout<SIMD2<Float>>.stride * foodPoints.count, index: 0)
                r.setVertexBytes(&params, length: MemoryLayout<SimParams>.stride, index: 1)
                r.setVertexBytes(&pelletSize, length: 4, index: 2)
                r.drawPrimitives(type: .point, vertexStart: 0, vertexCount: foodPoints.count)
            }

            if let swimmer = creature?.body {
                let strip = swimmer.outline()
                r.setRenderPipelineState(bodyPipeline)
                r.setVertexBytes(strip, length: MemoryLayout<SIMD4<Float>>.stride * strip.count, index: 0)
                r.setVertexBytes(&params, length: MemoryLayout<SimParams>.stride, index: 1)
                r.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: strip.count)
            }
            r.endEncoding()
        }

        cb.addCompletedHandler { [weak self] buffer in
            let ms = (buffer.gpuEndTime - buffer.gpuStartTime) * 1000
            var feel: [SIMD4<Float>] = []
            if let samples {
                let count = samples.length / MemoryLayout<SIMD4<Float>>.stride
                let p = samples.contents().bindMemory(to: SIMD4<Float>.self, capacity: count)
                feel = Array(UnsafeBufferPointer(start: p, count: count))
            }
            DispatchQueue.main.async {
                guard let self else { return }
                let n = creaturePoints.count
                if n > 0, feel.count >= n, n == self.creatureFeel.count { self.creatureFeel = Array(feel[0..<n]) }
                // Pellets may have been eaten or dropped since; only use the readings if they line up.
                if feel.count - n == foodPoints.count { self.waterAtFood = feel[n...].map { SIMD2($0.x, $0.y) } }
                self.record(gpu: ms)
            }
        }
        cb.present(drawable)
        cb.commit()
    }

    /// The creature senses the water it last felt, thinks, moves, and eats any food at its mouth.
    /// Returns its push on the water as splats.
    private func stepCreature(dt: Float) -> [Splat] {
        guard var fish = creature else { return [] }
        let n = fish.body.plan.nodeCount
        let feel = creatureFeel
        let around = Surroundings(water: feel[0..<n].map { SIMD2($0.x, $0.y) },
                                  scentLeft: feel[n].w, scentRight: feel[n + 1].w,
                                  warmth: feel[0].z, walls: SIMD2(Float(width), Float(height)))
        let push = fish.step(dt: dt, around: around)
        creature = fish
        let body = fish.body
        swimmerTrail.append((time, body.centre))
        swimmerTrail.removeAll { time - $0.time > 1.0 }

        let mouth = body.position[0] + body.heading * body.plan.halfWidth[0]
        food.removeAll { pellet in
            guard simd_distance(pellet.position, mouth) < Pellet.biteReach else { return false }
            eaten += 1
            lastFind = time - pellet.dropped
            print(String(format: "[Aqua] ate pellet %d, %.1f s after it was dropped%@", eaten, lastFind, blind ? " (nose blocked)" : ""))
            return true
        }

        // Spread each push over a small blob of water whose mass equals its area (one per cell),
        // so the water gains exactly the momentum the body lost.
        return zip(body.position, zip(push, body.plan.halfWidth)).map { pos, pair in
            let radius = max(1.5, pair.1)
            return Splat(pos: pos, force: pair.0 / (Float.pi * radius * radius), color: .zero, radius: radius, heat: 0)
        }
    }

    /// Pellets sink and drift with the water, and give off scent. Returns the scent as splats.
    private func stepFood(dt: Float) -> [Splat] {
        let w = Float(width), h = Float(height)
        if demo, time >= nextDemoFood {
            dropFood(at: SIMD2(Float.random(in: w * 0.15...w * 0.85), h * 0.08))
            nextDemoFood = time + 12
        }
        let water = waterAtFood.count == food.count ? waterAtFood : Array(repeating: .zero, count: food.count)
        for i in food.indices {
            var p = food[i].position + (water[i] + SIMD2(0, Pellet.sinkSpeed)) * dt
            p = simd_clamp(p, SIMD2(2, 2), SIMD2(w - 2, h - 2))
            food[i].position = p
        }
        return food.map { Splat(pos: $0.position, force: .zero, color: .zero, radius: 2, heat: 0, scent: Pellet.scent) }
    }

    /// What moves the water when nobody is touching it: a heater on the floor and the filter's outflow.
    private func ambientSources() -> [Splat] {
        let w = Float(width), h = Float(height)
        var sources: [Splat] = [
            // Heater: a slowly wandering warm spot on the floor.
            Splat(pos: SIMD2(w * (0.3 + 0.08 * sin(time * 0.21)), h - 4), force: .zero,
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

    private func record(gpu ms: Double) {
        let now = CACurrentMediaTime()
        gpuTimes.append(ms)
        frameStamps.append(now)
        frameStamps.removeAll { now - $0 > 1 }
        guard gpuTimes.count >= 60 else { return }
        var speed = 0.0
        if let first = swimmerTrail.first, let last = swimmerTrail.last, let fish = creature?.body, last.time > first.time {
            speed = Double(simd_distance(first.centre, last.centre) / (last.time - first.time) / fish.plan.length)
        }
        let stats = TankStats(gpuMilliseconds: gpuTimes.reduce(0, +) / Double(gpuTimes.count),
                              framesPerSecond: Double(frameStamps.count),
                              grid: "\(width)×\(height)", swimmerSpeed: speed,
                              eaten: eaten, lastFind: Double(lastFind))
        gpuTimes.removeAll()
        var senses = ""
        if let c = creature {
            senses = String(format: " · smell L %.2f R %.2f · glass L %.2f R %.2f · turn %+.3f drive %.2f",
                            c.senses[.scentLeft], c.senses[.scentRight], c.senses[.glassLeft], c.senses[.glassRight],
                            c.body.command.turn, c.body.command.drive)
        }
        print(String(format: "[Aqua] GPU %.2f ms/frame · %.0f fps · grid %@ · swimmer %.2f bodies/s%@%@", stats.gpuMilliseconds, stats.framesPerSecond, stats.grid, stats.swimmerSpeed, dry ? " (dry)" : "", senses))
        onStats?(stats)
    }
}
