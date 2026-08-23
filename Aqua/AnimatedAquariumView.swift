import SwiftUI

struct AnimatedAquariumView: View {
    let aquarium: Aquarium
    @StateObject private var animationController = AnimationController()
    @Environment(\.scenePhase) var scenePhase
    
    var body: some View {
        ZStack {
            // Background
            Image("MonochromeBackground")
                .resizable()
                .scaledToFill()
                .ignoresSafeArea()
            
            VStack {
                // Header
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(aquarium.title)
                            .font(.system(size: 28, weight: .bold))
                            .foregroundColor(.white)
                        Text(aquarium.description)
                            .font(.system(size: 14, weight: .regular))
                            .foregroundColor(.white.opacity(0.8))
                    }
                    Spacer()
                }
                .padding(20)
                
                Spacer()
                
                // Animated fish
                let fishName = ["Fish01", "Fish02", "Fish03", "Fish04", "Fish05"][animationController.currentFrame]
                Image(fishName)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 200)
                
                Spacer()
            }
        }
        .onAppear {
            animationController.start()
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            if newPhase == .active {
                animationController.start()
            } else {
                animationController.stop()
            }
        }
        .onDisappear {
            animationController.stop()
        }
    }
}

#Preview {
    AnimatedAquariumView(aquarium: Aquarium(id: "monochrome", title: "Monochrome", description: "A sleek black tank", imageName: "Monochrome"))
}
