//
//  OceanView.swift
//  Aqua — Betta Reef, 3D
//
//  SwiftUI host. UIViewRepresentable (not SceneView) so we own the
//  gesture recognizer and the render-loop delegate directly.
//
//  Controls: one thumb. Drag anywhere — horizontal bends your heading,
//  vertical pitches you up/down; holding eases you from drift to swim.
//  Release and you coast level again.
//

import SwiftUI
import SceneKit

struct OceanView: UIViewRepresentable {

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        let scene = OceanScene()
        view.scene = scene
        view.preferredFramesPerSecond = 60
        view.antialiasingMode = .multisampling4X
        view.rendersContinuously = true
        view.backgroundColor = .black

        let coordinator = context.coordinator
        coordinator.fish = FishController3D(scene: scene)
        coordinator.scene = scene
        view.pointOfView = coordinator.fish.cameraNode
        view.delegate = coordinator

        let pan = UIPanGestureRecognizer(target: coordinator,
                                         action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)

        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, SCNSceneRendererDelegate {
        var fish: FishController3D!
        var scene: OceanScene!
        private var lastTime: TimeInterval = 0
        private var lightingTimer: TimeInterval = 0

        // MARK: Gesture → steering input

        @objc func pan(_ g: UIPanGestureRecognizer) {
            guard let v = g.view else { return }
            switch g.state {
            case .began:
                fish.isTouching = true
            case .changed:
                let t = g.translation(in: v)
                // Normalize against a comfortable thumb arc, clamp to -1…1.
                fish.steerInput = CGPoint(
                    x: max(-1, min(1, t.x / 120)),
                    y: max(-1, min(1, t.y / 120)))
                fish.isTouching = true
            default:
                fish.isTouching = false
            }
        }

        // MARK: Render loop

        func renderer(_ renderer: SCNSceneRenderer,
                      updateAtTime time: TimeInterval) {
            let dt = lastTime == 0 ? Float(1.0 / 60.0)
                                   : Float(min(time - lastTime, 1.0 / 20.0))
            lastTime = time

            fish.update(dt: dt)

            lightingTimer += Double(dt)
            if lightingTimer > 60 {
                lightingTimer = 0
                let L = OceanLighting.current()
                DispatchQueue.main.async { [weak self] in
                    self?.scene.apply(lighting: L)
                }
            }
        }
    }
}

struct OceanScreen: View {
    var body: some View {
        OceanView()
            .ignoresSafeArea()
            .statusBarHidden(true)
    }
}

#Preview {
    OceanScreen()
}
