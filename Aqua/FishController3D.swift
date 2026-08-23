//
//  FishController3D.swift
//  Aqua — Betta Reef, 3D
//
//  One-thumb Subnautica-relaxed swimming:
//  the betta always drifts gently forward; drag to steer (yaw + pitch);
//  touching eases speed up, releasing eases it back to a drift.
//  Chase camera with soft lag. Walls are cushions, not collisions.
//

import SceneKit

final class FishController3D {

    let fishNode: SCNNode
    let cameraNode: SCNNode

    // Steering state (written by gestures, read by update)
    var steerInput = CGPoint.zero        // -1…1 each axis, from pan gesture
    var isTouching = false

    private var yaw: Float = 0
    private var pitch: Float = 0
    private var speed: Float = Ocean.cruiseSpeed
    private var swayPhase: Float = .random(in: 0...(2 * .pi))

    /// 0 far from glass → 1 at the glass (reflection hook, later).
    private(set) var wallProximity: Float = 0

    init(scene: SCNScene) {
        fishNode = FishController3D.makePlaceholderBetta()
        fishNode.position = SCNVector3(Ocean.width / 2,
                                       Ocean.height * 0.5,
                                       Ocean.depth / 2)
        scene.rootNode.addChildNode(fishNode)

        cameraNode = SCNNode()
        let cam = SCNCamera()
        cam.fieldOfView = 62
        cam.zNear = 0.05
        cam.zFar = 220
        cam.wantsHDR = true
        cam.bloomThreshold = 0.85
        cam.bloomIntensity = 0.55
        cam.bloomBlurRadius = 8
        cameraNode.camera = cam
        cameraNode.position = fishNode.position + SCNVector3(0, 1.0, 4.5)
        scene.rootNode.addChildNode(cameraNode)
    }

    // MARK: - Per-frame

    func update(dt: Float) {
        // 1. Steering: drag bends heading; input decays when released.
        yaw   -= Float(steerInput.x) * Ocean.yawRate * dt
        pitch -= Float(steerInput.y) * Ocean.pitchRate * dt
        pitch = min(max(pitch, -Ocean.pitchLimit), Ocean.pitchLimit)
        if !isTouching {
            // released: input springs back, pitch relaxes toward level
            steerInput.x *= CGFloat(exp(-3.0 * dt))
            steerInput.y *= CGFloat(exp(-3.0 * dt))
            pitch *= exp(-0.35 * dt)
        }

        // 2. Speed eases between drift and swim.
        let targetSpeed = isTouching ? Ocean.swimSpeed : Ocean.cruiseSpeed
        speed += (targetSpeed - speed) * min(Ocean.accelRate * dt, 1)

        // 3. Forward vector from yaw/pitch.
        let forward = SCNVector3(
            cos(pitch) * sin(yaw),
            sin(pitch),
            cos(pitch) * cos(yaw))

        // 4. Wall cushion: steer away + slow down near glass.
        applyWallCushion(dt: dt, forward: forward)

        // 5. Integrate with idle sway so drifting still breathes.
        swayPhase += dt * 1.5
        let sway = sin(swayPhase) * 0.06 * (speed < 1.5 ? 1 : 0.3)
        var p = fishNode.position
        p.x += forward.x * speed * dt
        p.y += (forward.y * speed + sway) * dt
        p.z += forward.z * speed * dt

        // Hard clamp (cushion should make this unreachable).
        p.x = min(max(p.x, 1.0), Ocean.width - 1.0)
        p.y = min(max(p.y, Ocean.floorY + 0.6), Ocean.surfaceY - 0.5)
        p.z = min(max(p.z, 1.0), Ocean.depth - 1.0)
        fishNode.position = p

        // 6. Orient the fish along its heading, banking into turns.
        let bank = -Float(steerInput.x) * 0.5
        fishNode.eulerAngles = SCNVector3(-pitch, yaw, bank)

        // 7. Chase camera: behind and slightly above, soft lag.
        let camTarget = p - forward * 4.2 + SCNVector3(0, 1.05, 0)
        let k = 1 - exp(-3.4 * dt)
        cameraNode.position = SCNVector3(
            cameraNode.position.x + (camTarget.x - cameraNode.position.x) * k,
            cameraNode.position.y + (camTarget.y - cameraNode.position.y) * k,
            cameraNode.position.z + (camTarget.z - cameraNode.position.z) * k)
        cameraNode.look(at: p + forward * 2.2)
    }

    // MARK: - Walls

    private func applyWallCushion(dt: Float, forward: SCNVector3) {
        let c = Ocean.wallCushion
        let p = fishNode.position

        let dists = [
            p.x - 1.0, (Ocean.width - 1.0) - p.x,
            p.y - (Ocean.floorY + 0.6), (Ocean.surfaceY - 0.5) - p.y,
            p.z - 1.0, (Ocean.depth - 1.0) - p.z
        ]
        let nearest = dists.min() ?? c
        wallProximity = max(0, 1 - nearest / c)
        guard nearest < c else { return }

        let s = pow(1 - nearest / c, 2)
        // Slow down as the glass nears…
        speed *= exp(-1.8 * s * dt)
        // …and bend yaw/pitch back toward open water.
        let center = SCNVector3(Ocean.width / 2, Ocean.height * 0.55, Ocean.depth / 2)
        let toCenter = center - p
        let targetYaw = atan2(toCenter.x, toCenter.z)
        var dYaw = (targetYaw - yaw).truncatingRemainder(dividingBy: 2 * .pi)
        if dYaw > .pi { dYaw -= 2 * .pi }
        if dYaw < -.pi { dYaw += 2 * .pi }
        yaw += dYaw * 0.8 * s * dt

        let horiz = max(sqrt(toCenter.x * toCenter.x + toCenter.z * toCenter.z), 0.001)
        let targetPitch = atan2(toCenter.y, horiz)
        pitch += (targetPitch - pitch) * 0.8 * s * dt
    }

    // MARK: - Placeholder betta (low-poly stand-in until real art)

    static func makePlaceholderBetta() -> SCNNode {
        let root = SCNNode()
        root.name = "betta"

        let bodyGeo = SCNCapsule(capRadius: 0.10, height: 0.42)
        let bodyMat = SCNMaterial()
        bodyMat.lightingModel = .physicallyBased
        bodyMat.diffuse.contents = UIColor(red: 0.22, green: 0.38, blue: 0.95, alpha: 1)
        bodyMat.metalness.contents = 0.15
        bodyMat.roughness.contents = 0.35
        bodyGeo.materials = [bodyMat]
        let body = SCNNode(geometry: bodyGeo)
        body.eulerAngles.x = .pi / 2          // capsule axis → forward (z)
        root.addChildNode(body)

        // Tail: two translucent fans that sway.
        let finMat = SCNMaterial()
        finMat.lightingModel = .constant
        finMat.diffuse.contents = UIColor(red: 0.48, green: 0.36, blue: 0.98, alpha: 0.55)
        finMat.isDoubleSided = true
        finMat.blendMode = .alpha
        finMat.writesToDepthBuffer = false

        for (dz, size, dur) in [(Float(-0.30), CGFloat(0.44), 1.7),
                                (Float(-0.22), CGFloat(0.30), 1.3)] {
            let fan = SCNPlane(width: size, height: size * 1.15)
            fan.cornerRadius = size / 2
            fan.materials = [finMat]
            let n = SCNNode(geometry: fan)
            n.position = SCNVector3(0, 0, dz)
            n.pivot = SCNMatrix4MakeTranslation(0, 0, Float(size) * 0.4)

            let sway = CABasicAnimation(keyPath: "eulerAngles.y")
            sway.fromValue = -0.35
            sway.toValue = 0.35
            sway.duration = dur
            sway.autoreverses = true
            sway.repeatCount = .infinity
            sway.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            n.addAnimation(sway, forKey: "sway")
            root.addChildNode(n)
        }

        // Eyes.
        for side: Float in [-1, 1] {
            let eye = SCNNode(geometry: SCNSphere(radius: 0.022))
            let em = SCNMaterial()
            em.lightingModel = .constant
            em.diffuse.contents = UIColor.white
            eye.geometry?.materials = [em]
            eye.position = SCNVector3(0.07 * side, 0.03, 0.16)
            root.addChildNode(eye)
        }

        return root
    }
}

// MARK: - Small vector conveniences

func + (a: SCNVector3, b: SCNVector3) -> SCNVector3 {
    SCNVector3(a.x + b.x, a.y + b.y, a.z + b.z)
}
func - (a: SCNVector3, b: SCNVector3) -> SCNVector3 {
    SCNVector3(a.x - b.x, a.y - b.y, a.z - b.z)
}
func * (a: SCNVector3, s: Float) -> SCNVector3 {
    SCNVector3(a.x * s, a.y * s, a.z * s)
}
