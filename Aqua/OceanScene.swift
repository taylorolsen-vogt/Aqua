//
//  OceanScene.swift
//  Aqua — Betta Reef, 3D
//
//  Builds the empty glowing water box:
//  fog volume · wobbling surface seen from below · caustic sand ·
//  god-ray billboards · drifting particulate · sun + ambient light.
//
//  Textures expected in the asset catalog: caustics_tile, god_ray, soft_particle.
//

import SceneKit

final class OceanScene: SCNScene {

    let sunNode = SCNNode()
    let ambientNode = SCNNode()
    private var surfaceMaterial: SCNMaterial!
    private var sandMaterial: SCNMaterial!
    private var rayMaterials: [SCNMaterial] = []

    override init() {
        super.init()
        buildWaterVolume()
        buildSurface()
        buildSand()
        buildGodRays()
        buildParticulate()
        buildLights()
        apply(lighting: .current())
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Water volume (fog is the water)

    private func buildWaterVolume() {
        fogDensityExponent = 1.6
        // fog colors set in apply(lighting:)
    }

    // MARK: - Surface, seen from below

    private func buildSurface() {
        let plane = SCNPlane(width: CGFloat(Ocean.width) * 1.6,
                             height: CGFloat(Ocean.depth) * 1.6)
        plane.widthSegmentCount = 160
        plane.heightSegmentCount = 72

        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor(red: 0.65, green: 0.85, blue: 0.95, alpha: 1)
        m.transparency = 0.42
        m.isDoubleSided = true
        m.writesToDepthBuffer = false
        m.blendMode = .screen

        // Geometry: three summed traveling waves — the wobble.
        m.shaderModifiers = [
            .geometry: """
            #pragma body
            float3 p = _geometry.position.xyz;
            float w = sin(p.x * 0.35 + u_time * 0.9) * 0.20
                    + sin(p.x * 0.90 - u_time * 1.4) * 0.08
                    + sin(p.y * 0.55 + u_time * 1.1) * 0.11;
            _geometry.position.z += w;
            """,
            // Fragment: fresnel silver — bright where you look along it,
            // clear when you look straight up through it.
            .surface: """
            #pragma body
            float f = pow(1.0 - abs(dot(normalize(_surface.view),
                                        normalize(_surface.normal))), 3.0);
            _surface.emission.rgb += float3(0.92, 0.96, 1.0) * f * 1.5;
            """
        ]

        surfaceMaterial = m
        plane.materials = [m]

        let node = SCNNode(geometry: plane)
        node.eulerAngles.x = -.pi / 2           // horizontal, facing down
        node.position = SCNVector3(Ocean.width / 2, Ocean.surfaceY, Ocean.depth / 2)
        node.name = "surface"
        rootNode.addChildNode(node)
    }

    // MARK: - Sand + caustics

    private func buildSand() {
        let plane = SCNPlane(width: CGFloat(Ocean.width) * 1.6,
                             height: CGFloat(Ocean.depth) * 1.6)
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(red: 0.82, green: 0.76, blue: 0.64, alpha: 1)
        m.roughness.contents = 0.95

        m.setValue(SCNMaterialProperty(contents: UIImage(named: "caustics_tile")!),
                   forKey: "causticsTex")
        m.setValue(NSNumber(value: 1.0), forKey: "causticStrength")
        m.setValue(NSValue(scnVector3: SCNVector3(1.0, 0.99, 0.86)),
                   forKey: "causticTint")

        m.shaderModifiers = [
            .surface: """
            #pragma arguments
            texture2d<float, access::sample> causticsTex;
            float causticStrength;
            float3 causticTint;
            #pragma body
            constexpr sampler cs(filter::linear, address::repeat);
            float2 uv = _surface.diffuseTexcoord * float2(16.0, 7.0);
            float2 uv1 = uv        + float2(u_time * 0.020,  u_time * 0.012);
            float2 uv2 = uv * 0.62 + float2(-u_time * 0.014, u_time * 0.008);
            float a = causticsTex.sample(cs, uv1).a;
            float b = causticsTex.sample(cs, uv2).a;
            float c = a * b * 1.9 + pow(a * b, 2.0) * 1.4;
            _surface.emission.rgb += causticTint * c * causticStrength;
            """
        ]

        sandMaterial = m
        plane.materials = [m]

        let node = SCNNode(geometry: plane)
        node.eulerAngles.x = -.pi / 2
        node.position = SCNVector3(Ocean.width / 2, Ocean.floorY, Ocean.depth / 2)
        node.name = "sand"
        rootNode.addChildNode(node)
    }

    // MARK: - God rays

    private func buildGodRays() {
        var x: Float = 4
        while x < Ocean.width - 3 {
            let z = Float.random(in: 4...(Ocean.depth - 4))
            let w = CGFloat.random(in: 1.6...4.5)
            let h = CGFloat(Ocean.surfaceY) * CGFloat.random(in: 0.75...1.0)

            let plane = SCNPlane(width: w, height: h)
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = UIImage(named: "god_ray")
            m.blendMode = .add
            m.writesToDepthBuffer = false
            m.readsFromDepthBuffer = true
            m.transparency = 0.12
            m.isDoubleSided = true
            plane.materials = [m]
            rayMaterials.append(m)

            let node = SCNNode(geometry: plane)
            node.position = SCNVector3(x, Ocean.surfaceY - Float(h) / 2, z)

            // Face the camera around Y only, so rays stay vertical.
            let billboard = SCNBillboardConstraint()
            billboard.freeAxes = .Y
            node.constraints = [billboard]

            // Slow sway.
            let sway = CABasicAnimation(keyPath: "eulerAngles.z")
            sway.fromValue = -Float.random(in: 0.03...0.08)
            sway.toValue = Float.random(in: 0.03...0.08)
            sway.duration = Double.random(in: 6...11)
            sway.autoreverses = true
            sway.repeatCount = .infinity
            sway.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            node.addAnimation(sway, forKey: "sway")

            rootNode.addChildNode(node)
            x += Float.random(in: 3.5...7.5)
        }
    }

    // MARK: - Particulate

    private func buildParticulate() {
        let p = SCNParticleSystem()
        p.particleImage = UIImage(named: "soft_particle")
        p.birthRate = 26
        p.particleLifeSpan = 24
        p.particleLifeSpanVariation = 8
        p.particleSize = 0.035
        p.particleSizeVariation = 0.03
        p.particleColor = UIColor(white: 1, alpha: 0.35)
        p.particleColorVariation = SCNVector4(0, 0, 0, 0.2)
        p.particleVelocity = 0.14           // slow rise
        p.particleVelocityVariation = 0.1
        p.emittingDirection = SCNVector3(0, 1, 0)
        p.spreadingAngle = 40
        p.blendMode = .additive
        p.emitterShape = SCNBox(width: CGFloat(Ocean.width),
                                height: CGFloat(Ocean.height),
                                length: CGFloat(Ocean.depth),
                                chamferRadius: 0)
        p.birthLocation = .volume

        let node = SCNNode()
        node.position = SCNVector3(Ocean.width / 2, Ocean.height / 2, Ocean.depth / 2)
        node.addParticleSystem(p)
        rootNode.addChildNode(node)
    }

    // MARK: - Lights

    private func buildLights() {
        let sun = SCNLight()
        sun.type = .directional
        sun.castsShadow = false
        sunNode.light = sun
        sunNode.eulerAngles = SCNVector3(-Float.pi / 2.35, 0.25, 0)
        rootNode.addChildNode(sunNode)

        let amb = SCNLight()
        amb.type = .ambient
        ambientNode.light = amb
        rootNode.addChildNode(ambientNode)
    }

    // MARK: - Day/night

    func apply(lighting L: OceanLighting) {
        fogColor = L.fog
        background.contents = L.fog
        fogStartDistance = L.fogStart
        fogEndDistance = L.fogEnd

        sunNode.light?.color = L.sun
        sunNode.light?.intensity = L.sunIntensity
        ambientNode.light?.color = L.ambient
        ambientNode.light?.intensity = L.ambientIntensity

        sandMaterial.setValue(NSNumber(value: Float(L.causticStrength)),
                              forKey: "causticStrength")
        sandMaterial.setValue(NSValue(scnVector3: L.causticTint),
                              forKey: "causticTint")

        for m in rayMaterials {
            m.transparency = L.rayAlpha * CGFloat.random(in: 0.75...1.25)
        }
    }
}
