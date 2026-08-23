import SwiftUI

struct ContentView: View {
    @State private var selectedAquariumID: Aquarium.ID?

    private let aquariums = Aquarium.sampleData

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let metrics = LayoutMetrics(width: proxy.size.width)

                ZStack {
                    backgroundGradient

                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: metrics.sectionSpacing) {
                            header(metrics: metrics)

                            Text("Choose your aquarium")
                                .font(.system(size: metrics.subtitleSize, weight: .medium, design: .rounded))
                                .foregroundStyle(Color(red: 0.42, green: 0.45, blue: 0.65))

                            LazyVStack(spacing: metrics.cardSpacing) {
                                ForEach(aquariums) { aquarium in
                                    NavigationLink(destination: destinationView(for: aquarium)) {
                                        AquariumCard(
                                            aquarium: aquarium,
                                            isSelected: selectedAquariumID == aquarium.id,
                                            metrics: metrics
                                        )
                                    }
                                    .simultaneousGesture(
                                        TapGesture().onEnded {
                                            selectedAquariumID = aquarium.id
                                        }
                                    )
                                }
                            }
                        }
                        .padding(.horizontal, metrics.horizontalPadding)
                        .padding(.top, metrics.topPadding)
                        .padding(.bottom, metrics.bottomContentPadding)
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    bottomBar(metrics: metrics)
                        .padding(.horizontal, metrics.horizontalPadding)
                        .padding(.bottom, metrics.bottomInsetPadding)
                }
            }
        }
    }

    @ViewBuilder
    private func destinationView(for aquarium: Aquarium) -> some View {
        if aquarium.id == "betta-pair" {
            OceanScreen()
        } else {
            AnimatedAquariumView(aquarium: aquarium)
                .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func header(metrics: LayoutMetrics) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Aqua")
                .font(.system(size: metrics.titleSize, weight: .regular, design: .serif))
                .foregroundStyle(Color(red: 0.09, green: 0.15, blue: 0.39))

            Spacer()
        }
    }

    private func bottomBar(metrics: LayoutMetrics) -> some View {
        HStack {
            Spacer()
            Button(action: {}) {
                HStack(spacing: 8) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: metrics.buttonIconSize, weight: .semibold))
                    Text("Add Widget")
                        .font(.system(size: metrics.buttonTitleSize, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(selectedAquariumID == nil ? Color(red: 0.49, green: 0.51, blue: 0.68) : .white)
                .padding(.vertical, metrics.buttonVerticalPadding)
                .padding(.horizontal, metrics.buttonHorizontalPadding)
                .background(
                    Capsule(style: .continuous)
                        .fill(
                            selectedAquariumID == nil
                            ? Color.white.opacity(0.0)
                            : Color(red: 0.32, green: 0.29, blue: 0.96)
                        )
                )
            }
            .buttonStyle(.plain)
            Spacer()
        }
    }

    private var backgroundGradient: some View {
        LinearGradient(
            colors: [
                Color(red: 0.98, green: 0.98, blue: 1.0),
                Color(red: 0.95, green: 0.96, blue: 1.0),
                Color(red: 0.99, green: 0.99, blue: 1.0)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            ZStack {
                Circle()
                    .fill(Color(red: 0.84, green: 0.87, blue: 1.0).opacity(0.35))
                    .blur(radius: 60)
                    .frame(width: 260, height: 260)
                    .offset(x: 160, y: 180)

                Circle()
                    .fill(Color.white.opacity(0.8))
                    .blur(radius: 70)
                    .frame(width: 300, height: 300)
                    .offset(x: -140, y: -160)
            }
        }
        .ignoresSafeArea()
    }
}

private struct LayoutMetrics {
    let width: CGFloat

    var horizontalPadding: CGFloat {
        clamp(width * 0.055, min: 14, max: 24)
    }

    var topPadding: CGFloat {
        clamp(width * 0.03, min: 10, max: 22)
    }

    var bottomContentPadding: CGFloat {
        clamp(width * 0.19, min: 72, max: 110)
    }

    var bottomInsetPadding: CGFloat {
        clamp(width * 0.02, min: 6, max: 12)
    }

    var sectionSpacing: CGFloat {
        clamp(width * 0.055, min: 14, max: 24)
    }

    var cardSpacing: CGFloat {
        clamp(width * 0.04, min: 12, max: 18)
    }

    var titleSize: CGFloat {
        clamp(width * 0.13, min: 42, max: 58)
    }

    var subtitleSize: CGFloat {
        clamp(width * 0.048, min: 16, max: 19)
    }

    var cardImageSize: CGFloat {
        clamp(width * 0.34, min: 108, max: 146)
    }

    var cardHorizontalPadding: CGFloat {
        clamp(width * 0.045, min: 12, max: 18)
    }

    var cardVerticalPadding: CGFloat {
        clamp(width * 0.04, min: 12, max: 16)
    }

    var cardCornerRadius: CGFloat {
        clamp(width * 0.08, min: 22, max: 34)
    }

    var cardTitleSize: CGFloat {
        clamp(width * 0.05, min: 17, max: 20)
    }

    var cardBodySize: CGFloat {
        clamp(width * 0.038, min: 13, max: 15)
    }

    var cardMinHeight: CGFloat {
        clamp(width * 0.42, min: 142, max: 178)
    }

    var buttonTitleSize: CGFloat {
        clamp(width * 0.043, min: 15, max: 17)
    }

    var buttonIconSize: CGFloat {
        clamp(width * 0.05, min: 17, max: 20)
    }

    var buttonVerticalPadding: CGFloat {
        clamp(width * 0.028, min: 8, max: 12)
    }

    var buttonHorizontalPadding: CGFloat {
        clamp(width * 0.048, min: 14, max: 22)
    }

    private func clamp(_ value: CGFloat, min: CGFloat, max: CGFloat) -> CGFloat {
        Swift.max(min, Swift.min(max, value))
    }
}

private struct AquariumCard: View {
    let aquarium: Aquarium
    let isSelected: Bool
    let metrics: LayoutMetrics

    var body: some View {
        HStack(spacing: 12) {
            Image(aquarium.imageName)
                .resizable()
                .scaledToFit()
                .frame(width: metrics.cardImageSize, height: metrics.cardImageSize)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))

            VStack(alignment: .leading, spacing: 12) {
                Text(aquarium.title)
                    .font(.system(size: metrics.cardTitleSize, weight: .semibold, design: .serif))
                    .foregroundStyle(Color(red: 0.09, green: 0.15, blue: 0.39))
                    .lineLimit(2)
                    .minimumScaleFactor(0.92)

                Text(aquarium.description)
                    .font(.system(size: metrics.cardBodySize, weight: .medium, design: .rounded))
                    .foregroundStyle(Color(red: 0.47, green: 0.49, blue: 0.69))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, metrics.cardHorizontalPadding)
        .padding(.vertical, metrics.cardVerticalPadding)
        .background(
            RoundedRectangle(cornerRadius: metrics.cardCornerRadius, style: .continuous)
                .fill(.white.opacity(0.78))
                .overlay(
                    RoundedRectangle(cornerRadius: metrics.cardCornerRadius, style: .continuous)
                        .stroke(
                            isSelected
                            ? Color(red: 0.32, green: 0.29, blue: 0.96).opacity(0.55)
                            : Color.white.opacity(0.92),
                            lineWidth: isSelected ? 2 : 1
                        )
                )
                .shadow(
                    color: isSelected
                    ? Color(red: 0.32, green: 0.29, blue: 0.30).opacity(0.22)
                    : Color(red: 0.29, green: 0.35, blue: 0.65).opacity(0.11),
                    radius: isSelected ? 30 : 26,
                    x: 0,
                    y: isSelected ? 16 : 14
                )
        )
        .frame(minHeight: metrics.cardMinHeight)
    }
}

#Preview {
    ContentView()
}
