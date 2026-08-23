import SwiftUI

class AnimationController: ObservableObject {
    @Published var currentFrame: Int = 0
    private var displayLink: CADisplayLink?
    private let frameCount = 5
    private let frameDuration: Float = 0.15 // seconds per frame
    private var elapsedTime: Float = 0
    
    func start() {
        guard displayLink == nil else { return }
        
        displayLink = CADisplayLink(
            target: self,
            selector: #selector(update)
        )
        displayLink?.add(to: .main, forMode: .common)
    }
    
    func stop() {
        displayLink?.invalidate()
        displayLink = nil
    }
    
    @objc private func update() {
        elapsedTime += Float(displayLink?.duration ?? 0)
        
        if elapsedTime >= frameDuration {
            elapsedTime = 0
            currentFrame = (currentFrame + 1) % frameCount
        }
    }
    
    deinit {
        stop()
    }
}
